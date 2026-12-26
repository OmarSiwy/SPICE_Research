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
//! GMRES (`solver.linear.gmres`) on the real equivalent `[Re J, -Im J; Im J, Re J]`
//! seen through two preconditioners, one after the other: by harmonics, the
//! orbit's mean `G + j(w + k w0) C`, the `S` harmonics the lanes of one complex
//! factor; then, on what that leaves, one march of backward Euler through the
//! period from rest, `(G_n + (jw + 1/h) C_n) p_n = r_n + C_(n-1) p_(n-1) / h`.
//! The first is exact for a circuit that does not bend and knows nothing of one
//! that switches; the second is the other way round (`docs/research/16-log.md`).
//! A transposed solve has the transposes, the march backwards. `D` is
//! antisymmetric, so `J^T y = G^T y + C^T (jw y - D y)`.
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

/// The most GMRES steps of one solve, as harmonic balance's; six circuits that switch take 10 to 45.
const depth = 128;

/// The share of the answer at which a solve ends, read through the preconditioners and so in the unknowns' own units: a
/// small signal is as good as `.ac` makes it, by a factor, whatever `reltol` asks of the orbit. A sideband far below the
/// carrier is wanted as well, and a residual in amperes and volts at once says nothing of either.
const share = 1e-12;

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
        /// The march: a factor a sample, one sample's matrix and vector, and what the harmonics leave.
        marched: []sparse_lu.ComplexNumeric,
        stepped: Split([]f64),
        point: Split([]f64),
        left: []f64,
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
            conversion.memory = try gpa.alloc(f64, samples * samples + 2 * samples + g_slots + c_slots + 8 * plane + 6 * plane + 2 * g_slots * samples + 2 * g_slots + 2 * n);
            errdefer gpa.free(conversion.memory);
            var rest = conversion.memory;
            conversion.d = take(&rest, samples * samples);
            conversion.roots = .{ .cos = take(&rest, samples), .sin = take(&rest, samples) };
            conversion.mean = .{ take(&rest, g_slots), take(&rest, c_slots) };
            inline for (.{ "rhs", "image", "result", "left" }) |field| @field(conversion, field) = take(&rest, 2 * plane);
            for (&conversion.work) |*work| work.* = .{ .re = take(&rest, plane), .im = take(&rest, plane) };
            conversion.admittances = .{ .re = take(&rest, g_slots * samples), .im = take(&rest, g_slots * samples) };
            conversion.stepped = .{ .re = take(&rest, g_slots), .im = take(&rest, g_slots) };
            conversion.point = .{ .re = take(&rest, n), .im = take(&rest, n) };
            assert(rest.len == 0);
            spectral.differentiation(samples, conversion.omega_pump, conversion.d);
            conversion.roots.fill();
            plane_math.mean(conversion.linearized.conductance(), samples, conversion.mean[0]);
            plane_math.mean(conversion.linearized.capacitance(), samples, conversion.mean[1]);
            conversion.order = try .init(gpa, context.linear.member.sparse_lu.symbolic, conversion.mean[0], 0, 1, context.accuracy, context.pool);
            errdefer conversion.order.deinit(gpa);
            conversion.factor = try .init(gpa, samples);
            errdefer conversion.factor.deinit(gpa);
            conversion.marched = try gpa.alloc(sparse_lu.ComplexNumeric, samples);
            errdefer gpa.free(conversion.marched);
            var made: usize = 0;
            errdefer for (conversion.marched[0..made]) |*one| one.deinit(gpa);
            while (made < samples) : (made += 1) conversion.marched[made] = try .init(gpa, 1);
            conversion.krylov = try .init(gpa, @intCast(2 * plane), @intCast(@min(2 * plane, depth)), 1);
            return conversion;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(conversion: *Self, gpa: Allocator) void {
            conversion.krylov.deinit(gpa);
            for (conversion.marched) |*one| one.deinit(gpa);
            gpa.free(conversion.marched);
            conversion.factor.deinit(gpa);
            conversion.order.deinit(gpa);
            gpa.free(conversion.memory);
            conversion.linearized.deinit(gpa);
            conversion.* = undefined;
        }

        /// Solves `J p = rhs` (forward) or `J^T y = rhs` (transposed) at
        /// the small-signal angular frequency `omega`; `rhs` is the real
        /// equivalent of a complex plane (`[unknown * S + sample]` real
        /// parts, then imaginary ones). Returns whether GMRES came
        /// to `share` of the answer; `solution()` holds the result either
        /// way. Errors: `OutOfMemory`.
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
            var pairs = try sparse_lu.factor(conversion.order.symbolic(), &conversion.factor, .{ .re = conversion.admittances.re, .im = conversion.admittances.im }, .of(context.accuracy), gpa, context.pool, context.width);
            pairs += try conversion.factorMarch(gpa, context, omega);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            const solved = probe.begin(site.io);
            // GMRES on the preconditioned system scaled by its tolerance: it stops at an estimate of 1.
            conversion.precondition(context, omega, direction, conversion.rhs, conversion.image);
            var norm: f64 = 0;
            for (conversion.image) |value| norm += value * value;
            const tolerance = share * @sqrt(norm);
            if (tolerance == 0 or !std.math.isFinite(tolerance)) {
                @memset(conversion.result, 0);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 0);
                return tolerance == 0;
            }
            for (conversion.rhs, conversion.image) |*into, value| into.* = value / tolerance;
            conversion.krylov.start(conversion.rhs, context.pool, context.width);
            var j: u16 = 0;
            while (conversion.krylov.running()) : (j += 1) {
                @memcpy(conversion.krylov.direction(j), conversion.krylov.vector(j));
                conversion.apply(context, omega, direction, conversion.krylov.direction(j), conversion.rhs);
                conversion.precondition(context, omega, direction, conversion.rhs, conversion.image);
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

        /// `out` is what the two preconditioners make of `in`: `z` from
        /// the harmonics, and the march's answer to what `in - J z` leaves.
        fn precondition(conversion: *Self, context: anytype, omega: f64, direction: Direction, in: []const f64, out: []f64) void {
            const left = conversion.left;
            conversion.harmonics(context, direction, in, out);
            conversion.apply(context, omega, direction, out, left);
            for (left, in) |*rest, value| rest.* = value - rest.*;
            conversion.march(context, direction, .{ .re = left[0 .. left.len / 2], .im = left[left.len / 2 ..] });
            for (out, left) |*sum, more| sum.* += more;
        }

        /// `out = M^-1 in` or `M^-T in`, `M` the mean: through the harmonics
        /// and the factor of each harmonic's `G + j(w + k w0) C`.
        fn harmonics(conversion: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            const plane = in.len / 2;
            const v: Split([]const f64) = .{ .re = in[0..plane], .im = in[plane..] };
            const y: Split([]f64) = .{ .re = out[0..plane], .im = out[plane..] };
            const bins = conversion.work[2];
            switch (direction) {
                .forward => {
                    spectral.forward(conversion.roots, v, bins);
                    sparse_lu.solve(&conversion.factor, bins, context.pool, context.width);
                    spectral.inverse(conversion.roots, .{ .re = bins.re, .im = bins.im }, y);
                },
                .transposed => {
                    // `M^T = F Lambda^T F^-1`: the transforms swap their order.
                    spectral.inverse(conversion.roots, v, bins);
                    sparse_lu.solveTransposed(&conversion.factor, bins, context.pool, context.width);
                    spectral.forward(conversion.roots, .{ .re = bins.re, .im = bins.im }, y);
                },
            }
        }

        /// One over the time between two samples.
        fn perStep(conversion: *const Self) f64 {
            return conversion.omega_pump * @as(f64, @floatFromInt(conversion.sample_count)) / (2 * std.math.pi);
        }

        /// Factors `G_n + (jw + 1/h) C_n` of every sample, each by itself:
        /// the march solves them one after the other. Returns the pairs.
        fn factorMarch(conversion: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!u64 {
            const samples = conversion.sample_count;
            const c = conversion.linearized.capacitance();
            var pairs: u64 = 0;
            for (conversion.marched, 0..) |*numeric, sample| {
                small_signal.admittance.fill(.{
                    .point_count = samples,
                    .conductance_slots = context.system.conductance.pattern.slotCount(),
                    .conductance = conversion.linearized.conductance(),
                    .capacitance = c,
                    .capacitance_slots = context.system.capacitance_slots,
                }, &.{@intCast(sample)}, &.{omega}, conversion.stepped);
                for (context.system.capacitance_slots, 0..) |slot, from| conversion.stepped.re[slot] += conversion.perStep() * c[laneIndex(from, sample, samples)];
                pairs += try sparse_lu.factor(conversion.order.symbolic(), numeric, .{ .re = conversion.stepped.re, .im = conversion.stepped.im }, .of(context.accuracy), gpa, context.pool, .w1);
            }
            return pairs;
        }

        /// `r` becomes `B^-1 r` or `B^-T r`, `B` backward Euler from rest:
        /// `B p = (G_n + (jw + 1/h) C_n) p_n - C_(n-1) p_(n-1) / h`.
        fn march(conversion: *Self, context: anytype, direction: Direction, r: Split([]f64)) void {
            const samples = conversion.sample_count;
            const pattern: Pattern = context.system.capacitance.pattern;
            const c = conversion.linearized.capacitance();
            const point = conversion.point;
            for (0..samples) |step| {
                const sample = if (direction == .forward) step else samples - 1 - step;
                for (point.re, point.im, 0..) |*re, *im, unknown| {
                    re.* = r.re[laneIndex(unknown, sample, samples)];
                    im.* = r.im[laneIndex(unknown, sample, samples)];
                }
                switch (direction) {
                    .forward => sparse_lu.solve(&conversion.marched[sample], point, context.pool, .w1),
                    .transposed => sparse_lu.solveTransposed(&conversion.marched[sample], point, context.pool, .w1),
                }
                for (point.re, point.im, 0..) |re, im, unknown| {
                    r.re[laneIndex(unknown, sample, samples)] = re;
                    r.im[laneIndex(unknown, sample, samples)] = im;
                }
                if (step + 1 == samples) break;
                // What this sample's charge hands to the next one of the march.
                const next = if (direction == .forward) sample + 1 else sample - 1;
                for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                    const row = pattern.row_of[slot].index();
                    const into, const from, const at = if (direction == .forward) .{ row, column, sample } else .{ column, row, next };
                    const value = conversion.perStep() * c[laneIndex(slot, at, samples)];
                    r.re[laneIndex(into, next, samples)] += value * point.re[from];
                    r.im[laneIndex(into, next, samples)] += value * point.im[from];
                };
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
