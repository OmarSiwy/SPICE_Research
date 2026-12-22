//! The conversion matrix of a periodic small-signal analysis: a periodic
//! steady state's waveform (`S` samples of a period) in; solves of the circuit linearised
//! along it, at a small-signal angular frequency `w`, out. With `p(t)` the
//! periodic envelope of a response `p(t) exp(jwt)`, the linearisation
//! `d/dt (C(t) dx) + G(t) dx = b` becomes, on the samples,
//! `J p = (G_n + jwC_n) p_n + sum_m D_nm C_m p_m = b`: the harmonic-balance
//! Jacobian shifted by `jw`, complex. Its harmonics are the sidebands
//! `w + k w0`. Forward solves give PAC (one input to every sideband);
//! transposed solves, `J^T y = c`, give PNOISE's transfers from every
//! source at every sideband to one output (the adjoint, R5). Each solve is
//! flexible GMRES (`solver.linear.gmres`) on the real equivalent `[Re J, -Im J; Im J, Re J]`,
//! preconditioned block-diagonally in harmonics by the orbit's mean
//! `G + j(w + k w0) C` (its transpose for a transposed solve), the `S`
//! harmonics the lanes of one complex factor. `D` is antisymmetric, so
//! `J^T y = G^T y + C^T (jw y - D y)`.
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! section 1 (the conversion matrix on the samples; PAC forward, PXF and
//! PNOISE by one adjoint solve) and `scripts/s05b.py` (`pac`) and
//! `s08_sup.py` (`pnoise`); Telichevesky, Kundert and White, DAC 1996.
//!
//! Contents:
//! - `pub const Direction = enum(u8)`: a forward or a transposed solve.
//! - `pub fn Conversion(comptime T: type) type`: the conversion matrix of one orbit on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, points: []const f64) Allocator.Error!Self`
//!     - `pub fn deinit(conversion: *Self, gpa: Allocator) void`
//!     - `pub fn solve(conversion: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64) Allocator.Error!bool`
//!     - `pub fn solution(conversion: *const Self) Split([]const f64)`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const take = core.take;
const solver = @import("solver");
const probe = @import("probe");
const small_signal = @import("small_signal");
const steady = solver.steady;
const sparse_lu = solver.linear.sparse_lu;
const spectral = steady.spectral;
const plane_math = @import("samples.zig");
const Split = sparse_lu.Split;
const Pattern = core.pattern.Pattern;

/// A forward solve (`J p = b`, PAC) or a transposed one (`J^T y = c`, PNOISE).
pub const Direction = enum(u8) { forward, transposed };

/// The most GMRES steps of one solve, as harmonic balance's.
const depth = 128;

/// The conversion matrix of one orbit on technique `T`. `context` names
/// the circuit, its layout, the system, the linear solver's symbolic part
/// (sparse LU), the accuracy options, the pool, the width and the site.
pub fn Conversion(comptime T: type) type {
    return struct {
        sample_count: u32,
        omega_pump: f64,
        /// `G_n` and `C_n` at every sample, the samples its lanes.
        linearized: small_signal.Linearized(T),
        memory: []f64,
        d: []f64,
        roots: spectral.Roots,
        mean: [2][]f64,
        /// The real equivalent of a right-hand side: real parts, then imaginary.
        rhs: []f64,
        /// A vector's `G v` or `C v`, its `C`-weighted part, and a vector's harmonics.
        work: [3]Split([]f64),
        admittances: Split([]f64),
        factor: sparse_lu.ComplexNumeric,
        order: small_signal.Order,
        /// The Krylov workspace of one system, the operator's scaled image and the solution.
        krylov: solver.linear.gmres.Space,
        image: []f64,
        result: []f64,

        const Self = @This();

        /// Linearises the circuit along a periodic steady state's waveform
        /// (`points`: `S + 1` points of the time then every unknown, the
        /// last at the period and equal to the first, as `pss` publishes
        /// them) and allocates the solves' planes. Caller owns it and must
        /// `deinit` it. Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts whole points, `3 <= S <= samples_max` and a positive period.
        pub fn init(gpa: Allocator, context: anytype, points: []const f64) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            assert(points.len % (n + 1) == 0);
            const samples: u32 = @intCast(points.len / (n + 1) - 1);
            assert(samples >= 3);
            assert(samples <= spectral.samples_max);
            const period = points[samples * (n + 1)];
            assert(period > 0);
            const plane = n * samples;
            const g_slots: usize = system.conductance.pattern.slotCount();
            const c_slots: usize = system.capacitance.pattern.slotCount();
            var conversion: Self = undefined;
            conversion.sample_count = samples;
            conversion.omega_pump = 2 * std.math.pi / period;
            conversion.linearized = try .init(gpa, context.circuit, context.layout, system, samples);
            errdefer conversion.linearized.deinit(gpa);
            for (0..samples) |sample| conversion.linearized.set(sample, points[sample * (n + 1) + 1 ..][0..n]);
            conversion.linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, context.site);
            conversion.memory = try gpa.alloc(f64, samples * samples + 2 * spectral.tableSize(samples) + g_slots + c_slots + 6 * plane + 6 * plane + 2 * g_slots * samples);
            errdefer gpa.free(conversion.memory);
            var rest = conversion.memory;
            conversion.d = take(&rest, samples * samples);
            conversion.roots = .{ .samples = samples, .cos = take(&rest, spectral.tableSize(samples)), .sin = take(&rest, spectral.tableSize(samples)) };
            conversion.mean = .{ take(&rest, g_slots), take(&rest, c_slots) };
            inline for (.{ "rhs", "image", "result" }) |field| @field(conversion, field) = take(&rest, 2 * plane);
            for (&conversion.work) |*work| work.* = .{ .re = take(&rest, plane), .im = take(&rest, plane) };
            conversion.admittances = .{ .re = take(&rest, g_slots * samples), .im = take(&rest, g_slots * samples) };
            assert(rest.len == 0);
            spectral.differentiation(samples, conversion.omega_pump, conversion.d);
            conversion.roots.fill();
            plane_math.mean(conversion.linearized.conductance(), samples, conversion.mean[0]);
            plane_math.mean(conversion.linearized.capacitance(), samples, conversion.mean[1]);
            conversion.order = try .init(gpa, context.linear.sparse_lu.symbolic, conversion.mean[0], 0, 1, context.accuracy, context.pool);
            errdefer conversion.order.deinit(gpa);
            conversion.factor = try .init(gpa, samples);
            errdefer conversion.factor.deinit(gpa);
            conversion.krylov = try .init(gpa, @intCast(2 * plane), @intCast(@min(2 * plane, depth)), 1);
            return conversion;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(conversion: *Self, gpa: Allocator) void {
            conversion.krylov.deinit(gpa);
            conversion.factor.deinit(gpa);
            conversion.order.deinit(gpa);
            gpa.free(conversion.memory);
            conversion.linearized.deinit(gpa);
            conversion.* = undefined;
        }

        /// Solves `J p = rhs` (forward) or `J^T y = rhs` (transposed) at
        /// the small-signal angular frequency `omega`; `rhs` is the real
        /// equivalent of a complex plane (`[unknown * S + sample]` real
        /// parts, then imaginary ones). Returns whether GMRES met
        /// `reltol` times the right-hand side's norm; `solution()` holds
        /// the result either way. Errors: `OutOfMemory`.
        /// Asserts the right-hand side's size.
        pub fn solve(conversion: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64) Allocator.Error!bool {
            const samples = conversion.sample_count;
            const site = context.site;
            assert(rhs.len == conversion.rhs.len);
            const factored = probe.begin(site.io);
            @memcpy(conversion.rhs, rhs);
            var omegas: [spectral.samples_max]f64 = undefined;
            const point_of_lane: [spectral.samples_max]u32 = @splat(0);
            for (omegas[0..samples], 0..) |*w, index| {
                w.* = omega + @as(f64, @floatFromInt(spectral.harmonicOf(samples, @intCast(index)))) * conversion.omega_pump;
            }
            small_signal.admittance.fill(.{
                .point_count = 1,
                .conductance_slots = context.system.conductance.pattern.slotCount(),
                .conductance = conversion.mean[0],
                .capacitance = conversion.mean[1],
                .capacitance_slots = context.system.capacitance_slots,
            }, point_of_lane[0..samples], omegas[0..samples], conversion.admittances);
            const pairs = try sparse_lu.factor(conversion.order.symbolic(), &conversion.factor, .{ .re = conversion.admittances.re, .im = conversion.admittances.im }, .of(context.accuracy), gpa, context.pool, context.width);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            const solved = probe.begin(site.io);
            // GMRES on the system scaled by its tolerance, `reltol` of the
            // right-hand side: it stops at an estimate of 1.
            var norm: f64 = 0;
            for (rhs) |value| norm += value * value;
            const tolerance = context.accuracy.reltol * @sqrt(norm);
            if (tolerance == 0) {
                @memset(conversion.result, 0);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 0);
                return true;
            }
            for (conversion.rhs) |*value| value.* /= tolerance;
            conversion.krylov.start(conversion.rhs, context.pool, context.width);
            var j: u16 = 0;
            while (conversion.krylov.running()) : (j += 1) {
                conversion.precondition(context, direction, conversion.krylov.vector(j), conversion.krylov.direction(j));
                conversion.apply(context, omega, direction, conversion.krylov.direction(j), conversion.image);
                for (conversion.image) |*value| value.* /= tolerance;
                conversion.krylov.arnoldi(j, conversion.image, context.pool, context.width);
            }
            conversion.krylov.combine(conversion.result, context.pool, context.width);
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, conversion.krylov.steps[0]);
            return conversion.krylov.converged[0];
        }

        /// The last solve's result: real and imaginary parts, `[unknown * S + sample]`.
        pub fn solution(conversion: *const Self) Split([]const f64) {
            const values = conversion.result;
            const plane = values.len / 2;
            return .{ .re = values[0..plane], .im = values[plane..] };
        }

        // ---- private ----

        /// `out = J in` or `J^T in`, on the real equivalent.
        fn apply(conversion: *Self, context: anytype, omega: f64, direction: Direction, in: []const f64, out: []f64) void {
            const system = context.system;
            const samples = conversion.sample_count;
            const plane = in.len / 2;
            const v: Split([]const f64) = .{ .re = in[0..plane], .im = in[plane..] };
            const y: Split([]f64) = .{ .re = out[0..plane], .im = out[plane..] };
            const g = conversion.linearized.conductance();
            const c = conversion.linearized.capacitance();
            const weighted = conversion.work[0];
            switch (direction) {
                .forward => {
                    // `y = G v + jw C v + D C v`.
                    const charges = conversion.work[1];
                    for ([2][]const f64{ v.re, v.im }, [2][]f64{ y.re, y.im }, [2][]f64{ charges.re, charges.im }) |part, into, charge| {
                        solver.linear.apply(system.conductance.pattern, g, part, into, samples, context.pool, context.width);
                        solver.linear.apply(system.capacitance.pattern, c, part, charge, samples, context.pool, context.width);
                    }
                    for (y.re, y.im, charges.re, charges.im) |*re, *im, charge_re, charge_im| {
                        re.* -= omega * charge_im;
                        im.* += omega * charge_re;
                    }
                    plane_math.derive(conversion.d, samples, charges.re, y.re, 1);
                    plane_math.derive(conversion.d, samples, charges.im, y.im, 1);
                },
                .transposed => {
                    // `y = G^T v + C^T (jw v - D v)`, `D^T = -D`.
                    @memcpy(weighted.re, v.im);
                    @memcpy(weighted.im, v.re);
                    for (weighted.re, weighted.im) |*re, *im| {
                        re.* *= -omega;
                        im.* *= omega;
                    }
                    plane_math.derive(conversion.d, samples, v.re, weighted.re, -1);
                    plane_math.derive(conversion.d, samples, v.im, weighted.im, -1);
                    for ([2][]const f64{ v.re, v.im }, [2][]f64{ y.re, y.im }, [2][]const f64{ weighted.re, weighted.im }) |part, into, scaled| {
                        transposed(system.conductance.pattern, g, part, into, samples);
                        transposedAdd(system.capacitance.pattern, c, scaled, into, samples);
                    }
                },
            }
        }

        /// `out = M^-1 in` or `M^-T in`: through the harmonics and the
        /// factor of each harmonic's `G + j(w + k w0) C`.
        fn precondition(conversion: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            const plane = in.len / 2;
            const v: Split([]const f64) = .{ .re = in[0..plane], .im = in[plane..] };
            const y: Split([]f64) = .{ .re = out[0..plane], .im = out[plane..] };
            const harmonics = conversion.work[2];
            switch (direction) {
                .forward => {
                    spectral.forward(conversion.roots, v, harmonics);
                    sparse_lu.solve(&conversion.factor, harmonics, context.pool, context.width);
                    spectral.inverse(conversion.roots, .{ .re = harmonics.re, .im = harmonics.im }, y);
                },
                .transposed => {
                    // `M^T = F Lambda^T F^-1`: the transforms swap their order.
                    spectral.inverse(conversion.roots, v, harmonics);
                    sparse_lu.solveTransposed(&conversion.factor, harmonics, context.pool, context.width);
                    spectral.forward(conversion.roots, .{ .re = harmonics.re, .im = harmonics.im }, y);
                },
            }
        }
    };
}

// ---- private ----


/// `y = A^T x` per lane, `A` the pattern with `values[laneIndex(slot, lane, lanes)]`:
/// each column's dot product with `x`.
fn transposed(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lanes: u32) void {
    @memset(y, 0);
    transposedAdd(pattern, values, x, y, lanes);
}

/// `y += A^T x` per lane.
fn transposedAdd(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lanes: u32) void {
    const n = pattern.unknownCount();
    assert(values.len == @as(usize, pattern.slotCount()) * lanes);
    assert(x.len == @as(usize, n) * lanes);
    assert(y.len == x.len);
    for (0..n) |column| {
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            for (0..lanes) |lane| y[laneIndex(column, lane, lanes)] += values[laneIndex(slot, lane, lanes)] * x[laneIndex(row, lane, lanes)];
        }
    }
}
