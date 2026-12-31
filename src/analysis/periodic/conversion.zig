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
//! GMRES (`matrix.gmres`) on the real equivalent `[Re J, -Im J; Im J, Re J]`
//! seen through two preconditioners, one after the other: by harmonics, the
//! orbit's mean `G + j(w + k w0) C`, the `S` harmonics the lanes of one complex
//! factor; then, on what that leaves, one march of backward Euler through the
//! period (`march.zig`). A transposed solve has the transposes. `D` is
//! antisymmetric, so `J^T y = G^T y + C^T (jw y - D y)`.
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! section 1 (the conversion matrix on the samples; PAC forward, PXF and
//! PNOISE by one adjoint solve) and `scripts/s05b.py` (`pac`) and
//! `s08_sup.py` (`pnoise`); Telichevesky, Kundert and White, DAC 1996.
//!
//! Contents:
//! - `pub const share`: the part of an answer at which a solve ends.
//! - `pub fn samplesOf(points: []const f64, unknown_count: u32) u32`: how many samples an orbit has.
//! - `pub fn Conversion(comptime T: type) type`: the conversion matrix of one orbit on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, points: []const f64) Allocator.Error!Self`
//!     - `pub fn deinit(conversion: *Self, gpa: Allocator) void`
//!     - `pub fn images(conversion: *const Self, context: anytype, direction: Direction, in: []const f64, rest: []f64, charge: []f64, scratch: []f64) void`
//! - `pub fn Behind(comptime T: type) type`: the preconditioners at one frequency.
//!     - `pub fn init(gpa: Allocator, conversion: *const Conversion(T)) Allocator.Error!Self`
//!     - `pub fn deinit(behind: *Self, gpa: Allocator) void`
//!     - `pub fn factorAt(behind: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!u64`
//!     - `pub fn answer(behind: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void`
//!     - `pub fn apply(behind: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void`
//! - `pub fn Solve(comptime T: type) type`: one solve at a time.
//!     - `pub fn init(gpa: Allocator, conversion: *const Conversion(T)) Allocator.Error!Self`
//!     - `pub fn deinit(work: *Self, gpa: Allocator) void`
//!     - `pub fn run(work: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64, start: ?[]const f64, part: f64) Allocator.Error!bool`
//! - `pub fn norm(values: []const f64) f64`
//! - `pub fn halves(values: []f64) Split([]f64)`: a real equivalent's two parts.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const take = core.take;
const matrix = @import("matrix");
const probe = @import("probe");
const small_signal = @import("small_signal");
const steady = @import("steady");
const sparse_lu = @import("sparse_lu");
const spectral = steady.spectral;
const Split = sparse_lu.Split;
const Pattern = core.pattern.Pattern;
const marching = @import("march.zig");
const Direction = marching.Direction;

/// The share of the answer at which a solve ends, read through the preconditioners and so in the unknowns' own units: a
/// small signal is as good as `.ac` makes it, by a factor, whatever `reltol` asks of the orbit. A sideband far below the
/// carrier is wanted as well, and a residual in amperes and volts at once says nothing of either.
pub const share = 1e-12;

/// The most GMRES steps of one solve, as harmonic balance's; six circuits that switch take 10 to 45.
const depth = 128;

/// The samples of an orbit as `pss` publishes it, its first point again at its end: `S + 1` points of the time and
/// `unknown_count` unknowns. Asserts whole points and two at least.
pub fn samplesOf(points: []const f64, unknown_count: u32) u32 {
    const stride = @as(usize, unknown_count) + 1;
    assert(points.len % stride == 0);
    assert(points.len >= 2 * stride);
    return @intCast(points.len / stride - 1);
}

/// The conversion matrix of one orbit on technique `T`: what every solve
/// about it reads and none writes. `context` names
/// the circuit, its layout, the system, the linear solver's symbolic part
/// (sparse LU), the accuracy options, the pool, the width and the site.
pub fn Conversion(comptime T: type) type {
    return struct {
        sample_count: u32,
        omega_pump: f64,
        /// `G_n` and `C_n` at every sample, the samples its lanes.
        linearized: small_signal.Linearized(T),
        memory: []align(64) f64,
        d: []f64,
        roots: spectral.Roots,
        mean: [2][]f64,
        order: small_signal.Order,

        const Self = @This();

        /// Linearises the circuit along a periodic steady state's waveform
        /// (`points`: `S + 1` points of the time then every unknown, the
        /// last at the period and equal to the first, as `pss` publishes
        /// them). Caller owns it and must
        /// `deinit` it. Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts whole points, `3 <= S <= samples_max` and a positive period.
        pub fn init(gpa: Allocator, context: anytype, points: []const f64) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            assert(points.len % (n + 1) == 0);
            const samples = samplesOf(points, system.unknown_count);
            assert(samples >= 3);
            assert(samples <= spectral.samples_max);
            const period = points[samples * (n + 1)];
            assert(period > 0);
            const g_slots: usize = system.conductance.pattern.slotCount();
            const c_slots: usize = system.capacitance.pattern.slotCount();
            var conversion: Self = undefined;
            conversion.sample_count = samples;
            conversion.omega_pump = 2 * std.math.pi / period;
            conversion.linearized = try .init(gpa, context.circuit, context.layout, system, samples);
            errdefer conversion.linearized.deinit(gpa);
            conversion.linearized.stage.leaveRest(context.circuit, context.layout);
            for (0..samples) |sample| conversion.linearized.set(sample, points[sample * (n + 1) + 1 ..][0..n]);
            conversion.linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, context.site);
            conversion.memory = try gpa.alignedAlloc(f64, .@"64", spectral.Roots.size(samples) + spectral.lagsOf(samples) + g_slots + c_slots);
            errdefer gpa.free(conversion.memory);
            var rest: []f64 = conversion.memory;
            conversion.roots = .{ .samples = samples, .table = take(&rest, spectral.Roots.size(samples)) };
            conversion.d = take(&rest, spectral.lagsOf(samples));
            conversion.mean = .{ take(&rest, g_slots), take(&rest, c_slots) };
            assert(rest.len == 0);
            spectral.differentiation(samples, conversion.omega_pump, conversion.d);
            conversion.roots.fill();
            spectral.mean(conversion.linearized.conductance(), samples, conversion.mean[0]);
            spectral.mean(conversion.linearized.capacitance(), samples, conversion.mean[1]);
            conversion.order = try .init(gpa, context.linear.member.sparse_lu.symbolic, conversion.mean[0], 0, 1, context.accuracy, context.pool);
            return conversion;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(conversion: *Self, gpa: Allocator) void {
            conversion.order.deinit(gpa);
            gpa.free(conversion.memory);
            conversion.linearized.deinit(gpa);
            conversion.* = undefined;
        }

        /// The two parts of the matrix, `J = J0 + jw C`, on a vector: `rest`
        /// becomes `J0 in`, `(G + D C) in`, and `charge` `C in`; or of the
        /// transpose, `(G^T - C^T D) in` and `C^T in`. All are real
        /// equivalents, `scratch` as well. Asserts the sizes.
        pub fn images(conversion: *const Self, context: anytype, direction: Direction, in: []const f64, rest: []f64, charge: []f64, scratch: []f64) void {
            const system = context.system;
            const samples = conversion.sample_count;
            const plane = in.len / 2;
            assert(rest.len == in.len and charge.len == in.len and scratch.len == in.len);
            const g = conversion.linearized.conductance();
            const c = conversion.linearized.capacitance();
            for ([2]usize{ 0, plane }) |first| {
                const v, const into, const q, const slope = .{ in[first..][0..plane], rest[first..][0..plane], charge[first..][0..plane], scratch[first..][0..plane] };
                switch (direction) {
                    .forward => {
                        matrix.apply(system.conductance.pattern, g, v, into, samples, context.pool, context.width);
                        matrix.apply(system.capacitance.pattern, c, v, q, samples, context.pool, context.width);
                        spectral.derive(context.pool, conversion.d, samples, q, into, 1);
                    },
                    .transposed => {
                        // `D^T = -D`.
                        @memset(slope, 0);
                        spectral.derive(context.pool, conversion.d, samples, v, slope, -1);
                        @memset(into, 0);
                        transposedAdd(system.conductance.pattern, g, v, into, samples);
                        transposedAdd(system.capacitance.pattern, c, slope, into, samples);
                        @memset(q, 0);
                        transposedAdd(system.capacitance.pattern, c, v, q, samples);
                    },
                }
            }
        }

        /// The circuit along the orbit at the small signal's `omega`, as the march reads it.
        fn along(conversion: *const Self, omega: f64) marching.Period {
            return .{
                .conductance = conversion.linearized.conductance(),
                .capacitance = conversion.linearized.capacitance(),
                .per_step = conversion.omega_pump * @as(f64, @floatFromInt(conversion.sample_count)) / (2 * std.math.pi),
                .omega = omega,
            };
        }
    };
}

/// The two preconditioners of a conversion matrix at one frequency, and the
/// planes an answer of theirs is worked out in: a worker's own. Vectors are the real
/// equivalents of complex planes (`[unknown * S + sample]` real parts, then imaginary ones).
pub fn Behind(comptime T: type) type {
    return struct {
        conversion: *const Conversion(T),
        omega: f64,
        memory: []f64,
        /// What the harmonics leave the march, and a vector's charge.
        left: []f64,
        charge: []f64,
        /// A vector's harmonics or its slope; free between two calls.
        bins: []f64,
        admittances: Split([]f64),
        factor: sparse_lu.ComplexNumeric,
        march: marching.March(.complex),

        const Self = @This();

        /// Allocates the planes, without factors yet. Caller owns them and must `deinit` them
        /// with `gpa`; `conversion` must outlive them. Errors: `OutOfMemory`.
        pub fn init(gpa: Allocator, conversion: *const Conversion(T)) Allocator.Error!Self {
            const samples = conversion.sample_count;
            const plane = conversion.order.ordered.n * @as(usize, samples);
            const slots = conversion.mean[0].len * samples;
            const memory = try gpa.alloc(f64, 6 * plane + 2 * slots);
            errdefer gpa.free(memory);
            var factor: sparse_lu.ComplexNumeric = try .init(gpa, samples);
            errdefer factor.deinit(gpa);
            var rest = memory;
            return .{
                .conversion = conversion,
                .omega = 0,
                .memory = memory,
                .left = take(&rest, 2 * plane),
                .charge = take(&rest, 2 * plane),
                .bins = take(&rest, 2 * plane),
                .admittances = .{ .re = take(&rest, slots), .im = take(&rest, slots) },
                .factor = factor,
                .march = try .init(gpa, samples),
            };
        }

        /// Frees the planes and the factors with the `gpa` that `init` used.
        pub fn deinit(behind: *Self, gpa: Allocator) void {
            behind.march.deinit(gpa);
            behind.factor.deinit(gpa);
            gpa.free(behind.memory);
            behind.* = undefined;
        }

        /// Factors both preconditioners at the small signal's angular frequency `omega`. Returns the pairs. Errors: `OutOfMemory`.
        pub fn factorAt(behind: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!u64 {
            const conversion = behind.conversion;
            const samples = conversion.sample_count;
            behind.omega = omega;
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
            }, point_of_lane[0..samples], omegas[0..samples], behind.admittances);
            const pairs = try sparse_lu.factor(conversion.order.symbolic(), &behind.factor, .{ .re = behind.admittances.re, .im = behind.admittances.im }, .of(context.accuracy), gpa, context.pool, context.width);
            return pairs + try behind.march.factor(gpa, context, conversion.order.symbolic(), conversion.along(omega), behind.admittances);
        }

        /// `out` is what the two make of `in`: `z` from
        /// the harmonics, and the march's answer to what `in - J z` leaves.
        pub fn answer(behind: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            const left = behind.left;
            behind.harmonics(context, direction, in, out);
            behind.apply(context, direction, out, left);
            for (left, in) |*rest, value| rest.* = value - rest.*;
            behind.march.solve(direction, context.system.capacitance.pattern, behind.conversion.along(behind.omega), halves(left));
            for (out, left) |*sum, more| sum.* += more;
        }

        /// `out = J in` or `J^T in`, at the same frequency.
        pub fn apply(behind: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            const plane = in.len / 2;
            behind.conversion.images(context, direction, in, out, behind.charge, behind.bins);
            for (out[0..plane], out[plane..], behind.charge[0..plane], behind.charge[plane..]) |*re, *im, charge_re, charge_im| {
                re.* -= behind.omega * charge_im;
                im.* += behind.omega * charge_re;
            }
        }

        // ---- private ----

        /// `out = M^-1 in` or `M^-T in`, `M` the mean: through the harmonics
        /// and the factor of each harmonic's `G + j(w + k w0) C`.
        fn harmonics(behind: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            const plane = in.len / 2;
            const v: Split([]const f64) = .{ .re = in[0..plane], .im = in[plane..] };
            const bins = halves(behind.bins);
            const roots = behind.conversion.roots;
            switch (direction) {
                .forward => {
                    spectral.forward(context.pool, roots, v, bins);
                    sparse_lu.solve(&behind.factor, bins, context.pool, context.width);
                    spectral.inverse(context.pool, roots, .{ .re = bins.re, .im = bins.im }, halves(out));
                },
                .transposed => {
                    // `M^T = F Lambda^T F^-1`: the transforms swap their order.
                    spectral.inverse(context.pool, roots, v, bins);
                    sparse_lu.solveTransposed(&behind.factor, bins, context.pool, context.width);
                    spectral.forward(context.pool, roots, .{ .re = bins.re, .im = bins.im }, halves(out));
                },
            }
        }
    };
}

/// One solve at a time with a conversion matrix, and its planes: a worker's own.
pub fn Solve(comptime T: type) type {
    return struct {
        behind: Behind(T),
        memory: []f64,
        /// A right-hand side, the operator's scaled image, and what the solve found.
        rhs: []f64,
        image: []f64,
        result: []f64,
        krylov: matrix.gmres.Space,
        /// How far off the start of the last solve was, over its size, as the preconditioners read it.
        off: f64,

        const Self = @This();

        /// Allocates the planes. Caller owns them and must `deinit` them
        /// with `gpa`; `conversion` must outlive them. Errors: `OutOfMemory`.
        pub fn init(gpa: Allocator, conversion: *const Conversion(T)) Allocator.Error!Self {
            var behind: Behind(T) = try .init(gpa, conversion);
            errdefer behind.deinit(gpa);
            const size = behind.left.len;
            const memory = try gpa.alloc(f64, 3 * size);
            errdefer gpa.free(memory);
            return .{ .behind = behind, .memory = memory, .rhs = memory[0..size], .image = memory[size..][0..size], .result = memory[2 * size ..], .krylov = try .init(gpa, @intCast(size), @intCast(@min(size, depth)), 1), .off = undefined };
        }

        /// Frees the planes with the `gpa` that `init` used.
        pub fn deinit(work: *Self, gpa: Allocator) void {
            work.krylov.deinit(gpa);
            gpa.free(work.memory);
            work.behind.deinit(gpa);
            work.* = undefined;
        }

        /// Solves `J p = rhs` (forward) or `J^T y = rhs` (transposed) at
        /// the small-signal angular frequency `omega` for what `start` leaves of it, or for all of it: `result`
        /// is the rest of the answer. It ends at `part` of the answer's size, as `start` has it or, without one, the
        /// preconditioners' first word. Returns whether
        /// GMRES came there. Errors: `OutOfMemory`. Asserts the right-hand side's size.
        pub fn run(work: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64, start: ?[]const f64, part: f64) Allocator.Error!bool {
            const site = context.site;
            assert(rhs.len == work.rhs.len);
            const factored = probe.begin(site.io, site.ledger);
            const pairs = try work.behind.factorAt(gpa, context, omega);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            const solved = probe.begin(site.io, site.ledger);
            @memcpy(work.rhs, rhs);
            if (start) |x| {
                work.behind.apply(context, direction, x, work.image);
                for (work.rhs, work.image) |*left, value| left.* -= value;
            }
            // GMRES on the preconditioned system scaled by its tolerance: it stops at an estimate of 1.
            work.behind.answer(context, direction, work.rhs, work.image);
            const made = norm(work.image);
            const size = if (start) |x| norm(x) else made;
            work.off = made / size;
            const tolerance = part * size;
            if (tolerance == 0 or !std.math.isFinite(tolerance)) {
                @memset(work.result, 0);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 0);
                return tolerance == 0;
            }
            for (work.rhs, work.image) |*into, value| into.* = value / tolerance;
            const krylov = &work.krylov;
            krylov.start(work.rhs, context.pool, context.width);
            var j: u16 = 0;
            while (krylov.running()) : (j += 1) {
                @memcpy(krylov.direction(j), krylov.vector(j));
                work.behind.apply(context, direction, krylov.direction(j), work.rhs);
                work.behind.answer(context, direction, work.rhs, work.image);
                for (work.image) |*value| value.* /= tolerance;
                krylov.arnoldi(j, work.image, context.pool, context.width);
            }
            krylov.combine(work.result, context.pool, context.width);
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, krylov.steps[0]);
            return krylov.converged[0];
        }
    };
}

/// The norm of a vector.
pub fn norm(values: []const f64) f64 {
    var sum: f64 = 0;
    for (values) |value| sum += value * value;
    return @sqrt(sum);
}

/// The real and the imaginary parts of a real equivalent.
pub fn halves(values: []f64) Split([]f64) {
    return .{ .re = values[0 .. values.len / 2], .im = values[values.len / 2 ..] };
}

// ---- private ----

/// `y += A^T x` per lane, `A` the pattern with `values[laneIndex(slot, lane, lanes)]`: each column's dot product with `x`.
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
