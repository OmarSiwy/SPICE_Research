//! Harmonic balance on the collocation basis: a circuit, a guess of one
//! period's `S` samples and the period in; the samples of the periodic
//! steady state (and, for an autonomous circuit, its period) out. The
//! samples are the lanes of one device stage, so every device is evaluated
//! at every sample in one batched call, and the residual is the circuit's
//! own at each sample plus the spectral derivative of the charges,
//! `R_n = f(x_n) - b(t_n) + sum_m D_nm q(x_m)`. Newton's matrix
//! `J = diag(G_n) + (D x I) diag(C_m)` is never formed: each Newton step
//! solves `J dx = -R` by flexible GMRES (`matrix.gmres`), applying `J` from the stage's
//! `G_n` and `C_n`, preconditioned block-diagonally in harmonics by the
//! period's mean `G + jkwC` for `k = 0 .. K`, a complex factor for each
//! eight of them (`eights.zig`). A round that takes more than `smooth_steps` steps
//! is of a circuit that switches, which the mean does not see: from there on one march of backward Euler
//! through the period answers what the mean leaves (`march.zig`, P18). An autonomous circuit adds the angular
//! frequency as an unknown, `dR/dw = (D q) / w`, and the phase row
//! `x_0[p] = level`. Newton's acceptance is SPICE's on every sample (a
//! limited sample or the first iteration is not accepted, and an accepted
//! solve takes its last step too, DECISIONS SC10); GMRES stops at `reltol`
//! times the Newton residual (decision 6.1: derived from the user's
//! tolerance, DECISIONS P3). Where that ends nowhere, nodes that only capacitors hold are looked for, and solved with their charges (`islands.zig`);
//! and where it still ends nowhere, a driven circuit's sources are let in by parts, each begun where the last one ended (DECISIONS P34).
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` sections 1
//! (the collocation view: `diag(g_n) + D diag(c_n)`) and 7 (matrix-free
//! GMRES, the block-diagonal preconditioner `G_avg + jkwC_avg`) and
//! `scripts/s05_hb.py` (`hb_full`); round 3 `timescales/REPORT.md` 3.1 (P1,
//! the incumbent preconditioner) and 3.3 (autonomous harmonic balance);
//! Kundert, White and Sangiovanni-Vincentelli, Steady-State Methods for
//! Simulating Analog and Microwave Circuits, Kluwer 1990.
//!
//! Contents:
//! - `pub const Result = struct`: what one solve reached.
//! - `pub const Hold = struct`: a source held at a value, or none.
//! - `pub fn Balance(comptime T: type) type`: one query's harmonic balance on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, harmonics: u16, autonomous: bool) Allocator.Error!Self`
//!     - `pub fn deinit(balance: *Self, gpa: Allocator) void`
//!     - `pub fn solve(balance: *Self, gpa: Allocator, context: anytype, guess: []const f64, period: f64, phase: ?Phase, hold: Hold) Allocator.Error!Result`
//!     - `pub fn solution(balance: *const Self) []const f64`
//!     - `pub fn growing(balance: *Self, gpa: Allocator, context: anytype, found: Result) Allocator.Error!registry.analysis.Push`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const take = core.take;
const matrix = @import("matrix");
const nonlinear = @import("nonlinear");
const rowWithin = @import("nonlinear").newton.rowWithin;
const probe = @import("probe");
const assembly = @import("assembly");
const small_signal = @import("small_signal");
const steady = @import("steady");
const spectral = steady.spectral;
const Eights = @import("eights.zig").Eights;
const Islands = @import("islands.zig").Islands;
const Rows = @import("rows.zig").Rows;
const marching = @import("march.zig");
const lasting = @import("lasting.zig");
const registry = @import("registry");
const Phase = steady.shooting.Phase;
const waveform = core.circuit.waveform;

/// What one harmonic-balance solve reached: whether Newton accepted, its
/// iterations, the GMRES iterations under them, the period (the
/// guess's for a driven circuit) and whether its sources came in by parts. The samples are `Balance.solution()`.
pub const Result = struct { converged: bool, iterations: u16, krylov: u32, period: f64, parted: bool = false };

/// A source held at a value through the period (a sweep's point): a row
/// of the source table, or none (`maxInt`).
pub const Hold = struct { source: u32 = std.math.maxInt(u32), volts: f64 = 0 };

/// The most GMRES steps of one Newton step: the block preconditioner keeps
/// a solve to 2 to 73 on round 3's ladder.
const depth = 128;

/// The steps after which a round's solve takes the march in: smooth circuits
/// end in 2 to 12 with the mean alone, and pay for no march.
const smooth_steps = 12;

/// Of the sources' motion let in by parts: the first part and the least that is tried, how many in a row that were solved double the next,
/// the rounds one may take, whose successes took 25 at the most, and the rounds of all, of which the longest way that was met took 1,950.
const part_first = 0.25;
const part_least = 1e-4;
const parts_solved = 3;
const part_rounds = 25;
const parts_rounds = 2500;

/// One query's harmonic balance on technique `T`: its `S = 2K + 1` samples
/// are the lanes of its device stage. `context` names the circuit, its
/// layout, the system, the linear solver's symbolic part (sparse LU), the
/// accuracy options, the pool, the width and the site.
pub fn Balance(comptime T: type) type {
    return struct {
        sample_count: u32,
        autonomous: bool,
        memory: []align(64) f64,
        /// The samples, `[unknown * S + sample]`, then ground at zero.
        x: []f64,
        /// `D q` at the iterate.
        derived: []f64,
        /// The charges at the iterate, then a vector's `C v`.
        product: []f64,
        /// The right-hand side `-R`, with the phase row last when autonomous.
        rhs: []f64,
        d: []f64,
        roots: spectral.Roots,
        times: []f64,
        held_volts: []f64,
        base: []f64,
        /// The period's mean `G` and `C`, one lane each.
        mean: [2][]f64,
        held: []u32,
        limited: []bool,
        volts: []f64,
        /// The factors of the mean `G + jkwC`, and the pivot order they and the march stand on.
        eights: Eights,
        /// `G` and `C` by rows.
        rows: [2]Rows,
        /// The march behind the mean, from the first round on that wants it, and its matrices.
        march: ?marching.March(.real) = null,
        marches: bool = true,
        stepped: []f64 = &.{},
        /// The nodes that only capacitors hold, once they were `asked` for and there are some.
        islands: ?Islands = null,
        asked: bool = false,
        /// The share of what each source moves from its volts at rest that is let in.
        share: f64 = 1,
        /// The sources' volts at the samples, `[source * S + sample]`, in place of what their shapes say; the caller's.
        given: ?[]const f64 = null,
        stage: assembly.Stage,
        /// A stage of one lane, for a round whose samples all stand at one point, and that point with ground.
        one: assembly.Stage,
        point: []f64,
        planes: T.Planes,
        /// The Krylov workspace of one system, and its scaled right-hand
        /// side, the operator's scaled image and the solution.
        krylov: matrix.gmres.Space,
        scaled: []f64,
        image: []f64,
        step: []f64,

        const Self = @This();

        /// Allocates the planes of `2 * harmonics + 1` samples and stamps
        /// the step-size planes once. Caller owns it and must `deinit` it.
        /// Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts at least one harmonic and at most `samples_max` samples.
        pub fn init(gpa: Allocator, context: anytype, harmonics: u16, autonomous: bool) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const samples: u32 = 2 * @as(u32, harmonics) + 1;
            assert(harmonics >= 1);
            assert(samples <= spectral.samples_max);
            const plane = n * samples;
            const length = plane + @intFromBool(autonomous);
            const g_slots: usize = system.conductance.pattern.slotCount();
            const c_slots: usize = system.capacitance.pattern.slotCount();
            var balance: Self = undefined;
            balance.sample_count = samples;
            balance.autonomous = autonomous;
            balance.memory = try gpa.alignedAlloc(f64, .@"64", spectral.Roots.size(samples) + (plane + samples) + 3 * plane + 4 * length + spectral.lagsOf(samples) + 2 * samples + n + 1 + g_slots + c_slots);
            errdefer gpa.free(balance.memory);
            var rest: []f64 = balance.memory;
            balance.roots = .{ .samples = samples, .table = take(&rest, spectral.Roots.size(samples)) };
            balance.x = take(&rest, plane + samples);
            inline for (.{ "derived", "product", "base" }) |field| @field(balance, field) = take(&rest, plane);
            inline for (.{ "rhs", "scaled", "image", "step" }) |field| @field(balance, field) = take(&rest, length);
            balance.d = take(&rest, spectral.lagsOf(samples));
            balance.times = take(&rest, samples);
            balance.held_volts = take(&rest, samples);
            balance.point = take(&rest, n + 1);
            balance.mean = .{ take(&rest, g_slots), take(&rest, c_slots) };
            assert(rest.len == 0);
            balance.roots.fill();
            balance.held = try gpa.alloc(u32, samples);
            errdefer gpa.free(balance.held);
            balance.limited = try gpa.alloc(bool, samples);
            errdefer gpa.free(balance.limited);
            balance.volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * samples);
            errdefer gpa.free(balance.volts);
            balance.eights = try .init(gpa, context.site.io, n, @as(usize, harmonics) + 1);
            errdefer balance.eights.deinit(gpa);
            balance.rows[0] = try .init(gpa, system.conductance.pattern);
            errdefer balance.rows[0].deinit(gpa);
            balance.rows[1] = try .init(gpa, system.capacitance.pattern);
            errdefer balance.rows[1].deinit(gpa);
            balance.stage = try .init(gpa, context.circuit, context.layout, samples, .none);
            errdefer balance.stage.deinit(gpa);
            balance.one = try .init(gpa, context.circuit, context.layout, 1, .none);
            errdefer balance.one.deinit(gpa);
            inline for (.{ "stage", "one" }) |field| @field(balance, field).leaveRest(context.circuit, context.layout);
            balance.planes = try .init(gpa, system, samples);
            errdefer balance.planes.deinit(gpa);
            balance.krylov = try .init(gpa, @intCast(length), @intCast(@min(length, depth)), 1);
            balance.march = null;
            balance.marches = true;
            balance.stepped = &.{};
            balance.islands = null;
            balance.asked = false;
            balance.share = 1;
            balance.given = null;
            // The step-size planes at zero with every source at zero (DECISIONS T4).
            @memset(balance.point, 0);
            @memset(balance.volts, 0);
            balance.evaluateOnce(.step_size, context);
            T.stampLinear(system, context.circuit, balance.stage, &balance.planes, balance.volts, context.pool, context.width, context.site);
            @memcpy(balance.base, balance.planes.offset);
            return balance;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(balance: *Self, gpa: Allocator) void {
            if (balance.march) |*march| march.deinit(gpa);
            gpa.free(balance.stepped);
            if (balance.islands) |*islands| islands.deinit(gpa);
            balance.krylov.deinit(gpa);
            balance.planes.deinit(gpa);
            balance.one.deinit(gpa);
            balance.stage.deinit(gpa);
            for (&balance.rows) |*rows| rows.deinit(gpa);
            balance.eights.deinit(gpa);
            gpa.free(balance.volts);
            gpa.free(balance.limited);
            gpa.free(balance.held);
            gpa.free(balance.memory);
            balance.* = undefined;
        }

        /// Solves for the periodic steady state from `guess` (the `S`
        /// samples of one period, `[unknown * S + sample]`) at `period`
        /// seconds: driven when `phase` is null, else autonomous with the
        /// period an unknown and `x_0[entry] = level`. Afterwards
        /// `solution()` holds the point after Newton's last step. Errors:
        /// `OutOfMemory`. Asserts the guess's size and a positive period.
        pub fn solve(balance: *Self, gpa: Allocator, context: anytype, guess: []const f64, period: f64, phase: ?Phase, hold: Hold) Allocator.Error!Result {
            const most = context.accuracy.itl1;
            var result = try balance.newton(gpa, context, guess, period, phase, hold, most);
            if (!result.converged and !balance.asked) {
                balance.asked = true;
                const found = try balance.lookForIslands(gpa, context, guess, period, phase);
                // One that had stopped short for the asking goes on as it is.
                if (found or result.iterations < most) result = try balance.newton(gpa, context, guess, period, phase, hold, most);
            }
            if (!result.converged and balance.march != null) {
                // Whole steps can go round for ever where those that the mean alone breaks off at `depth` arrive (P18).
                balance.marches = false;
                result = try balance.newton(gpa, context, guess, period, phase, hold, most);
            }
            // An oscillator has no source that moves it.
            return if (result.converged or phase != null) result else balance.byParts(gpa, context, guess, period, hold);
        }

        /// The samples after Newton's last step.
        pub fn solution(balance: *const Self) []const f64 {
            return balance.x[0..balance.derived.len];
        }

        /// The push that grows about the period that `solve` `found`, if one is seen to grow at its samples
        /// (`lasting.zig`). It is worked out in the place of what the devices staged: nothing but `solution` may follow. Errors: `OutOfMemory`.
        pub fn growing(balance: *Self, gpa: Allocator, context: anytype, found: Result) Allocator.Error!registry.analysis.Push {
            const samples: usize = balance.sample_count;
            return lasting.growing(gpa, context, .{
                .samples = samples,
                .points = samples * found.krylov / 56,
                .steps = samples,
                .per_second = @as(f64, @floatFromInt(samples)) / found.period,
                .conductance = .{ .values = balance.planes.jacobian, .entry_stride = samples, .sample_stride = 1 },
                .capacitance = .{ .values = balance.planes.capacitance, .entry_stride = samples, .sample_stride = 1 },
                .free = &.{ balance.stage.limited, balance.stage.cells },
            }, balance.autonomous);
        }

        // ---- private ----

        /// `solve` of a driven circuit with the sources' motion let in by parts from `guess` on, which at none of it is the answer: each part
        /// begins at the samples of the last, the next is as large behind one that was solved, twice behind three, and a quarter of it behind one that was not.
        fn byParts(balance: *Self, gpa: Allocator, context: anytype, guess: []const f64, period: f64, hold: Hold) Allocator.Error!Result {
            const from = try gpa.dupe(f64, guess);
            defer gpa.free(from);
            defer balance.share = 1;
            balance.marches = true;
            var reached: f64 = 0;
            var part: f64 = part_first;
            var solved: u32 = 0;
            var all: Result = .{ .converged = false, .iterations = 0, .krylov = 0, .period = period, .parted = true };
            while (part >= part_least and all.iterations < parts_rounds) {
                balance.share = @min(1, reached + part);
                const result = try balance.newton(gpa, context, from, period, null, hold, part_rounds);
                all.iterations += result.iterations;
                all.krylov += result.krylov;
                all.converged = result.converged and balance.share == 1;
                if (all.converged) break;
                if (!result.converged) {
                    solved = 0;
                    part /= 4;
                    continue;
                }
                solved += 1;
                if (solved % parts_solved == 0) part *= 2;
                reached = balance.share;
                @memcpy(from, balance.solution());
            }
            return all;
        }

        /// Finds the nodes that only capacitors hold, with the charge they have in `guess`. Whether there are any.
        fn lookForIslands(balance: *Self, gpa: Allocator, context: anytype, guess: []const f64, period: f64, phase: ?Phase) Allocator.Error!bool {
            const plane = balance.derived.len;
            @memcpy(balance.x[0..plane], guess);
            balance.residualAt(context, 2 * std.math.pi / period, phase, true);
            spectral.mean(balance.planes.jacobian, balance.sample_count, balance.mean[0]);
            var islands: Islands = undefined;
            if (!try islands.init(gpa, context, balance.mean[0], balance.product, balance.sample_count)) return false;
            balance.islands = islands;
            return true;
        }

        /// `solve` with what is known of the islands, in `most` rounds. Where they were not asked for, it stops at a mean that has no factor.
        fn newton(balance: *Self, gpa: Allocator, context: anytype, guess: []const f64, period: f64, phase: ?Phase, hold: Hold, most: u16) Allocator.Error!Result {
            const samples = balance.sample_count;
            const plane = balance.derived.len;
            assert(guess.len == plane);
            assert(period > 0);
            assert((phase != null) == balance.autonomous);
            @memcpy(balance.x[0..plane], guess);
            @memset(balance.x[plane..], 0);
            @memset(balance.held, hold.source);
            @memset(balance.held_volts, hold.volts);
            if (phase) |pinned| balance.x[pinned.entry * samples] = pinned.level;
            var omega = 2 * std.math.pi / period;
            var krylov_iterations: u32 = 0;
            const site = context.site;
            for (0..most) |iteration| {
                balance.residualAt(context, omega, phase, iteration == 0);
                try balance.precondition(gpa, context, omega);
                if (balance.islands) |*islands| islands.close(balance.product, balance.rhs[0..plane]);
                if (balance.eights.factors[0].singular[0] and !balance.asked and iteration + 1 < most)
                    return .{ .converged = false, .iterations = @intCast(iteration + 1), .krylov = krylov_iterations, .period = period };
                const solved = probe.begin(site.io, site.ledger);
                // GMRES on the system scaled by its tolerance, `reltol` of the
                // right-hand side: it stops at an estimate of 1.
                const tolerance = context.accuracy.reltol * norm(balance.rhs);
                if (tolerance > 0) {
                    for (balance.scaled, balance.rhs) |*scaled, value| scaled.* = value / tolerance;
                    balance.krylov.start(balance.scaled, context.pool, context.width);
                    // Nodes that only capacitors hold have a matrix of their own, which the march has not.
                    const marches = balance.marches and balance.islands == null;
                    if (marches and balance.march != null) try balance.factorMarch(gpa, context, omega);
                    var j: u16 = 0;
                    while (balance.krylov.running()) : (j += 1) {
                        balance.preconditioned(context, balance.krylov.vector(j), balance.krylov.direction(j));
                        if (marches and j == smooth_steps and balance.march == null) try balance.factorMarch(gpa, context, omega);
                        if (marches and balance.march != null) balance.marchBehind(context, omega, phase, balance.krylov.vector(j), balance.krylov.direction(j));
                        balance.apply(context, omega, phase, balance.krylov.direction(j), balance.image);
                        for (balance.image) |*value| value.* /= tolerance;
                        balance.krylov.arnoldi(j, balance.image, context.pool, context.width);
                    }
                    balance.krylov.combine(balance.step, context.pool, context.width);
                } else @memset(balance.step, 0);
                krylov_iterations += balance.krylov.steps[0];
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, balance.krylov.steps[0]);
                const converging = probe.begin(site.io, site.ledger);
                const step = balance.step;
                const frequency_step = if (balance.autonomous) step[plane] else 0;
                const settled = iteration > 0 and
                    std.mem.findScalar(bool, balance.limited, true) == null and
                    balance.within(context, step[0..plane]) and
                    @abs(frequency_step) <= context.accuracy.reltol * @abs(omega) and
                    try balance.balanced(gpa, context);
                for (balance.x[0..plane], step[0..plane]) |*value, change| value.* += change;
                omega += frequency_step;
                probe.end(converging, site.io, site.ledger, site.worker, site.query, .converge, samples);
                if (settled) return .{ .converged = true, .iterations = @intCast(iteration + 1), .krylov = krylov_iterations, .period = 2 * std.math.pi / omega };
                if (!std.math.isFinite(omega) or omega <= 0) break;
            }
            return .{ .converged = false, .iterations = most, .krylov = krylov_iterations, .period = 2 * std.math.pi / omega };
        }

        /// The sources at the sample times, the devices at every sample
        /// (`G_n`, `C_n`, the charges), `D q`, and `rhs = -R`, the phase
        /// row's too: GMRES leaves a share of the residual in that row, and
        /// each step would add its own (DECISIONS SC11). Where a solve `begins`
        /// nothing is limited, and samples that all stand at one point, as those of a
        /// driven circuit do, are evaluated once.
        fn residualAt(balance: *Self, context: anytype, omega: f64, phase: ?Phase, begins: bool) void {
            const system = context.system;
            const samples_count = balance.sample_count;
            const plane = balance.derived.len;
            spectral.differentiation(samples_count, omega, balance.d);
            for (balance.times, 0..) |*time, sample| time.* = 2 * std.math.pi / omega * @as(f64, @floatFromInt(sample)) / @as(f64, @floatFromInt(samples_count));
            const sources = context.circuit.voltage_sources;
            if (balance.given) |volts| @memcpy(balance.volts, volts) else waveform.steadyValuesAt(sources.shapes, sources.parameter_starts, sources.parameters, balance.times, balance.held, balance.held_volts, balance.volts);
            if (balance.share != 1) for (sources.volts, 0..) |volts, source| {
                const rest = if (source == balance.held[0]) balance.held_volts[0] else volts;
                for (balance.volts[source * samples_count ..][0..samples_count]) |*value| value.* = rest + balance.share * (value.* - rest);
            };
            T.stampSources(system, &balance.planes, balance.base, balance.volts);
            if (begins and balance.standsStill()) {
                for (balance.point, 0..) |*value, unknown| value.* = balance.x[unknown * samples_count];
                assembly.seedLimits(context.circuit, context.layout, &balance.one, balance.point, context.pool);
                balance.evaluateOnce(.iteration, context);
            } else {
                if (begins) assembly.seedLimits(context.circuit, context.layout, &balance.stage, balance.x, context.pool);
                assembly.linearize(.iteration, context.circuit, context.layout, &balance.stage, balance.x, context.pool, context.width, context.site);
            }
            assembly.limitedLanes(context.circuit, context.layout, &balance.stage, balance.limited);
            T.assemble(system, balance.stage, &balance.planes, balance.x[0..plane], context.pool, context.width, context.site);
            const assembled = probe.begin(context.site.io, context.site.ledger);
            T.capacitance(system, &balance.stage, &balance.planes, context.pool, context.width);
            T.charges(system, &balance.stage, &balance.planes, balance.x[0..plane], balance.product, context.pool, context.width);
            @memset(balance.derived, 0);
            spectral.derive(context.pool, balance.d, samples_count, balance.product, balance.derived, 1);
            for (balance.rhs[0..plane], balance.planes.residual, balance.derived) |*r, static, dynamic| r.* = -(static + dynamic);
            if (phase) |pinned| balance.rhs[plane] = pinned.level - balance.x[pinned.entry * samples_count];
            probe.end(assembled, context.site.io, context.site.ledger, context.site.worker, context.site.query, .assemble, plane);
        }

        /// The devices of `plane` at `point`, evaluated once, and what that staged given to every sample.
        fn evaluateOnce(balance: *Self, plane: core.circuit.ValuePlane, context: anytype) void {
            assembly.linearize(plane, context.circuit, context.layout, &balance.one, balance.point, context.pool, context.width, context.site);
            inline for (.{ "cells", "unknowns", "limited" }) |name| spread(context.pool, @field(balance.one, name), balance.sample_count, @field(balance.stage, name));
            balance.stage.moved_known = balance.one.moved_known;
            @memset(balance.stage.moved_lanes, balance.one.moved_lanes[0]);
        }

        /// Whether no unknown moves over the period.
        fn standsStill(balance: *const Self) bool {
            const samples: usize = balance.sample_count;
            for (0..balance.point.len) |unknown| {
                const wave = balance.x[unknown * samples ..][0..samples];
                if (!std.mem.allEqual(f64, wave, wave[0])) return false;
            }
            return true;
        }

        /// The period's mean `G` and `C`, and the factors of `G + jkwC`,
        /// `k = 0 .. K`, on the order of the mean `G`.
        fn precondition(balance: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!void {
            const system = context.system;
            const site = context.site;
            const factored = probe.begin(site.io, site.ledger);
            const samples_count = balance.sample_count;
            spectral.mean(balance.planes.jacobian, samples_count, balance.mean[0]);
            spectral.mean(balance.planes.capacitance, samples_count, balance.mean[1]);
            var ordered = context.linear.member.sparse_lu.symbolic;
            var points: small_signal.admittance.Points = .{
                .point_count = 1,
                .conductance_slots = system.conductance.pattern.slotCount(),
                .conductance = balance.mean[0],
                .capacitance = balance.mean[1],
                .capacitance_slots = system.capacitance_slots,
            };
            if (balance.islands) |*islands| {
                islands.fill(balance.mean[0], balance.mean[1]);
                ordered = &islands.symbolic;
                points = .{ .point_count = 1, .conductance_slots = @intCast(islands.conductance.len), .conductance = islands.conductance, .capacitance = islands.capacitance, .capacitance_slots = islands.slots };
            }
            const pairs = try balance.eights.factor(gpa, context, ordered, points, omega);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
        }

        /// `out = J in`: `G_n` and `D C_m` on the samples, a row's at once, the frequency's
        /// column `(D q) / w` and the phase row when autonomous.
        fn apply(balance: *Self, context: anytype, omega: f64, phase: ?Phase, in: []const f64, out: []f64) void {
            const samples_count = balance.sample_count;
            const plane = balance.derived.len;
            const Product = struct { balance: *const Self, in: []const f64, out: []f64 };
            spectral.stretches(context.pool, plane / samples_count, samples_count, Product{ .balance = balance, .in = in[0..plane], .out = out[0..plane] }, struct {
                fn stretch(planes: Product, count: usize, first: usize, end: usize) void {
                    const own = planes.balance;
                    for (first..end) |row| {
                        const into, const charge = .{ planes.out[row * count ..][0..count], own.product[row * count ..][0..count] };
                        own.rows[0].times(row, own.planes.jacobian, planes.in, into);
                        own.rows[1].times(row, own.planes.capacitance, planes.in, charge);
                        spectral.deriveEntry(own.d, charge, into, 1);
                    }
                }
            }.stretch);
            if (phase) |pinned| {
                for (out[0..plane], balance.derived) |*value, dynamic| value.* += in[plane] * dynamic / omega;
                out[plane] = in[pinned.entry * samples_count];
            }
            if (balance.islands) |*islands| islands.sums(balance.product, out[0..plane]);
        }

        /// `out = M^-1 in`, `M` the mean; the frequency's entry unchanged.
        fn preconditioned(balance: *Self, context: anytype, in: []const f64, out: []f64) void {
            const plane = balance.derived.len;
            balance.eights.answer(context, balance.roots, in[0..plane], out[0..plane]);
            if (balance.autonomous) out[plane] = in[plane];
        }

        /// The circuit along the iterate, as the march reads it.
        fn along(balance: *const Self, omega: f64) marching.Period {
            return .{ .conductance = balance.planes.jacobian, .capacitance = balance.planes.capacitance, .per_step = omega * @as(f64, @floatFromInt(balance.sample_count)) / (2 * std.math.pi) };
        }

        /// The march's factors of this round, on the order of its mean.
        fn factorMarch(balance: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!void {
            if (balance.stepped.len == 0) balance.stepped = try gpa.alloc(f64, balance.planes.jacobian.len);
            const seated: marching.March(.real) = try .init(gpa, balance.sample_count);
            if (balance.march) |*march| march.deinit(gpa);
            balance.march = seated;
            _ = try balance.march.?.factor(gpa, context, balance.eights.order.?.symbolic(), balance.along(omega), balance.stepped);
        }

        /// `out`, the mean's answer to `in`, and the march's to what that leaves.
        fn marchBehind(balance: *Self, context: anytype, omega: f64, phase: ?Phase, in: []const f64, out: []f64) void {
            const plane = balance.derived.len;
            // The scaled right-hand side is the Krylov space's by now.
            const left = balance.scaled;
            balance.apply(context, omega, phase, out, left);
            for (left, in) |*rest, value| rest.* = value - rest.*;
            balance.march.?.solve(.forward, context.system.capacitance.pattern, balance.along(omega), left[0..plane]);
            for (out[0..plane], left[0..plane]) |*sum, more| sum.* += more;
        }

        /// Whether every row balances at every sample, the charges' rates counted (DECISIONS C12), by the last residual.
        fn balanced(balance: *Self, gpa: Allocator, context: anytype) Allocator.Error!bool {
            const room = try gpa.alloc(f64, nonlinear.balance.roomOf(context));
            defer gpa.free(room);
            // The solve is over, and its scaled right-hand side with it.
            const plane = balance.derived.len;
            for (balance.scaled[0..plane], if (balance.islands) |islands| islands.kept else balance.rhs[0..plane]) |*residual, side| residual.* = -side;
            for (0..balance.sample_count) |sample| {
                if (nonlinear.balance.missing(room, context, .{ .lanes = balance.sample_count, .x = balance.x, .planes = &balance.planes, .cells = balance.stage.cells, .residual = balance.scaled }, sample) != null) return false;
            }
            return true;
        }

        /// Whether `step` passes SPICE's test on every sample.
        fn within(balance: *const Self, context: anytype, step: []const f64) bool {
            const accuracy = context.accuracy;
            const samples_count = balance.sample_count;
            for (balance.x[0..step.len], step, 0..) |value, change, at| {
                const floor = if (context.system.voltage[at / samples_count]) accuracy.vntol else accuracy.abstol;
                if (!rowWithin(core.lanes.Lanes(f64, 1), value, value + change, floor, accuracy.reltol)) return false;
            }
            return true;
        }
    };
}

// ---- private ----

/// Every value of `from` into all `samples` of its entry of `to`.
fn spread(pool: *exec.Pool, from: []const f64, samples: usize, to: []f64) void {
    assert(to.len == from.len * samples);
    const Planes = struct { from: []const f64, to: []f64 };
    spectral.stretches(pool, from.len, samples, Planes{ .from = from, .to = to }, struct {
        fn stretch(planes: Planes, count: usize, first: usize, end: usize) void {
            for (planes.from[first..end], first..) |value, entry| @memset(planes.to[entry * count ..][0..count], value);
        }
    }.stretch);
}

fn norm(values: []const f64) f64 {
    var sum: f64 = 0;
    for (values) |value| sum += value * value;
    return @sqrt(sum);
}
