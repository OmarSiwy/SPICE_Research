//! The steady state of a circuit driven by several tones: a circuit, a box of their phases (`steady.box`), what the sources
//! put at each product and the orbit of the strongest tone alone in; the harmonics of every node at every product, and how
//! far they still move, out. Newton on all products at once: each round evaluates the devices at the box's phases, projects
//! currents and charges onto the products with the devices' own slopes as second samples, and solves `J dY = -R` by
//! flexible GMRES, `J` the same projection of the products with those slopes. Behind it stands the mean of the orbit's
//! slopes, `G0 + j v C0`, made once and with one factor for all products within a tenth in frequency.
//! The first round stands on the orbit, whose slopes are there: it evaluates nothing. Each block of products of one weak
//! order is weighed by its own residual, so that a product of a millionth gets its digits; what nobody asks for is held to
//! the smallest that is. A linear step is no finer than the round can use.
//! The phases move by a third of a spacing each round. What an answer owes to where they stand shows by itself: a round that
//! moves the products that are asked for no less than the one before says what the count of phases is worth, and that is told.
//! Cites: as `steady.box`; Y. Saad, SIAM J. Sci. Comput. 14(2), 1993 (flexible GMRES); docs/DECISIONS.md P36.
//!
//! Contents:
//! - `pub const Drive = struct`: what a source puts at a product.
//! - `pub fn drivesOf(arena: Allocator, circuit: *const Circuit, rows: []const u32, box: *const Box) Allocator.Error!?[]const Drive`
//! - `pub const told`: from what share on a product that the phases move is told.
//! - `pub const Outputs = struct`, `pub const Moved = struct`, `pub const Result = struct`: what is asked for, what moves, and what a solve reached and took.
//! - `pub fn Tones(comptime T: type) type`: one query's box on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, box: *Box, drives: []const Drive, orbit: *const Balance(T)) Allocator.Error!Self`
//!     - `pub fn deinit(tones: *Self, gpa: Allocator) void`
//!     - `pub fn solve(tones: *Self, context: anytype, outputs: Outputs) Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const exec = @import("exec");
const probe = @import("probe");
const matrix = @import("matrix");
const sparse_lu = @import("sparse_lu");
const device = @import("device");
const assembly = @import("assembly");
const small_signal = @import("small_signal");
const Split = sparse_lu.Split;
const Balance = @import("balance.zig").Balance;
const Rows = @import("rows.zig").Rows;
const alone = @import("alone.zig");
const boxes = @import("steady").box;
const Box = boxes.Box;
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// What a source puts at a product of the box: its complex amplitude there, in the row that says its volts.
pub const Drive = struct { row: u32, product: u32, re: f64, im: f64 };

/// The unknowns that are asked for, and the volts below which one is not: its largest product is no more.
pub const Outputs = struct { unknowns: []const core.UnknownId, least: f64 = 0 };

/// By what share of itself a product of an unknown is moved.
pub const Moved = struct { share: f64 = 0, unknown: core.UnknownId = .from(0), product: u32 = 0 };

/// What a solve reached: whether it ended, and which product the phases move the most wherever they stand, nothing for none; and what it took: the
/// phases that were evaluated, the Krylov steps and the products solved.
pub const Result = struct {
    converged: bool = false,
    moved: Moved = .{},
    rounds: u32 = 0,
    evaluated: u32 = 0,
    steps: u32 = 0,
    solves: u32 = 0,
};

/// The rounds one solve takes: 4 to 6 on all circuits but one of sixty.
const rounds_max = 12;
/// The most Krylov steps of a round.
const depth = 80;
/// The products that are asked for: up to this harmonic of the strongest tone and this order in the others, down to this share of their output's largest.
const order_asked = 3;
const faint = 1e-5;
/// Above this share a product is not left to what the rounds promise: the last one moved it by less than `told`.
const loud_from = 1e-4;
pub const told = 5e-3;
/// A solve ends where the next round would still find less than this share.
const ends_at = 1e-3;
/// The products one solve takes side by side, and the entries a worker takes at a time.
const lanes = 8;
const stretch = 16;

/// The harmonics of every source of `circuit` at the products of `box`, whose rows are `rows`, in `arena`; null where one moves with a tone that the box does not hold.
pub fn drivesOf(arena: Allocator, circuit: *const Circuit, rows: []const u32, box: *const Box) Allocator.Error!?[]const Drive {
    const axes = box.axes[0..box.count];
    const sources = circuit.voltage_sources;
    var drives: std.ArrayList(Drive) = .empty;
    for (sources.shapes, sources.parameter_starts, rows) |kind, first, row| {
        const parameters = sources.parameters[first..];
        const low, const high = waveform.span(kind, parameters);
        if (low == high) {
            try drives.append(arena, .{ .row = row, .product = 0, .re = waveform.steadyValue(kind, parameters, 0), .im = 0 });
        } else if (kind == .sine) {
            const offset, const amplitude, const hertz, const delay, const damping, const phase = parameters[0..6].*;
            const product = box.find((if (damping == 0) boxes.productOf(axes, hertz) else null) orelse return null).?;
            // `a sin(w t + p)` is `a / 2j` times `exp(j p)` at the product, and the conjugate at the other.
            const turned = phase * std.math.pi / 180 - 2 * std.math.pi * hertz * delay;
            try drives.append(arena, .{ .row = row, .product = 0, .re = offset, .im = 0 });
            try drives.append(arena, .{ .row = row, .product = product, .re = amplitude / 2 * @sin(turned), .im = -amplitude / 2 * @cos(turned) });
        } else {
            const at = for (axes, 0..) |axis, at| {
                if (waveform.repeats(kind, parameters, 1 / axis.hertz)) break at;
            } else return null;
            // By points enough for a corner to fall on one but for a ten-thousandth of the period.
            const points = 1 << 14;
            for (0..@as(usize, axes[at].harmonics) + 1) |k| {
                const by = 2 * std.math.pi * @as(f64, @floatFromInt(k)) / points;
                var sum: [2]f64 = @splat(0);
                for (0..points) |point| {
                    const value = waveform.steadyValue(kind, parameters, @as(f64, @floatFromInt(point)) / points / axes[at].hertz) / points;
                    sum[0] += value * @cos(by * @as(f64, @floatFromInt(point)));
                    sum[1] -= value * @sin(by * @as(f64, @floatFromInt(point)));
                }
                var mix: boxes.Mix = @splat(0);
                mix[at] = @intCast(k);
                try drives.append(arena, .{ .row = row, .product = box.find(mix).?, .re = sum[0], .im = sum[1] });
            }
        }
    }
    return drives.items;
}

/// One query's box on technique `T`. `context` names the circuit, its layout, the system, the linear solver's symbolic part (sparse LU), the accuracy options,
/// the pool, the width and the site. A plane has an entry's values side by side: `2 H` numbers of its products, or `P` of its phases.
pub fn Tones(comptime T: type) type {
    return struct {
        box: *Box,
        drives: []const Drive,
        n: usize,
        /// Reals of an entry's products.
        span: usize,
        memory: []align(64) f64,
        /// The wave, the orbit it starts from, a round's residual and step, and what the operator makes of a direction.
        harmonics: []f64,
        start: []f64,
        residual: []f64,
        step: []f64,
        image: []f64,
        /// At the phases: a wave and its slope along the last axis; the currents and the charges there.
        values: []f64,
        slopes: []f64,
        currents: []f64,
        charges: []f64,
        /// `G` and `C` at the phases, `[slot * P + phase]`, and by rows.
        slots: [2][]f64,
        rows: [2]Rows,
        /// The devices at one row of the strongest tone's phases at a time, whatever the box.
        stage: assembly.Stage,
        planes: T.Planes,
        point: []f64,
        point_charge: []f64,
        limited: []bool,
        /// Whether some model limits its own volts.
        limits: bool,
        /// The orbit's mean at each bunch of products.
        order: small_signal.Order,
        factors: []sparse_lu.ComplexNumeric,
        /// What a residual is weighed by: of a product, by the block of its weak harmonics; of a row that says a source's volts, by what a volt there drives.
        weight: []f64,
        scale: []f64,
        block_of: []u32,
        /// The products that have something to be answered, a few at a time.
        live: []u32,
        tasks: std.ArrayList(Task),
        krylov: matrix.gmres.Space,
        solo: exec.Pool,
        /// A worker's own, `room` values each.
        rooms: []f64,
        room: usize,
        result: Result,

        const Self = @This();
        /// Products `live[first..][0..count]`, all of bunch `bunch`.
        const Task = struct { bunch: u32, first: u32, count: u32 };

        /// Allocates the planes, and takes from `orbit`, the strongest tone alone solved on the box's first axis, its wave, its slopes and their mean, which is
        /// factored. `box` and `drives` must outlive it. Caller owns it and must `deinit` it with `gpa`. Errors: `OutOfMemory`, with nothing left allocated.
        pub fn init(gpa: Allocator, context: anytype, box: *Box, drives: []const Drive, orbit: *const Balance(T)) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const strong: usize = box.phases[0];
            assert(orbit.sample_count == strong);
            const phases, const span = .{ @as(usize, box.all), 2 * box.mixes.len };
            const counts = [2]usize{ system.conductance.pattern.slotCount(), system.capacitance.pattern.slotCount() };
            const room = @max(box.room + 4 * phases + 2 * span, 4 * lanes * n);
            var tones: Self = undefined;
            tones.box, tones.drives, tones.n, tones.span, tones.result = .{ box, drives, n, span, .{} };
            tones.memory = try gpa.alignedAlloc(f64, .@"64", 5 * n * span + (4 * n + counts[0] + counts[1]) * phases + (2 * n + 1) * strong + box.mixes.len + n + room * context.pool.workerCount());
            errdefer gpa.free(tones.memory);
            var rest: []f64 = tones.memory;
            inline for (.{ "harmonics", "start", "residual", "step", "image" }) |field| @field(tones, field) = take(&rest, n * span);
            inline for (.{ "values", "slopes", "currents", "charges" }) |field| @field(tones, field) = take(&rest, n * phases);
            for (&tones.slots, counts) |*slots, count| slots.* = take(&rest, count * phases);
            tones.point, tones.point_charge = .{ take(&rest, (n + 1) * strong), take(&rest, n * strong) };
            tones.weight, tones.scale = .{ take(&rest, box.mixes.len), take(&rest, n) };
            tones.rooms, tones.room = .{ rest, room };
            const words = try gpa.alloc(u32, 2 * box.mixes.len);
            errdefer gpa.free(words);
            tones.block_of, tones.live = .{ words[0..box.mixes.len], words[box.mixes.len..] };
            tones.limited = try gpa.alloc(bool, strong);
            errdefer gpa.free(tones.limited);
            tones.tasks = try .initCapacity(gpa, box.bunches.len + box.mixes.len / lanes);
            errdefer tones.tasks.deinit(gpa);
            tones.rows[0] = try .init(gpa, system.conductance.pattern);
            errdefer tones.rows[0].deinit(gpa);
            tones.rows[1] = try .init(gpa, system.capacitance.pattern);
            errdefer tones.rows[1].deinit(gpa);
            tones.stage = try .init(gpa, context.circuit, context.layout, @intCast(strong), .none);
            errdefer tones.stage.deinit(gpa);
            tones.planes = try .init(gpa, system, @intCast(strong));
            errdefer tones.planes.deinit(gpa);
            tones.krylov = try .init(gpa, @intCast(n * span), depth, 1);
            errdefer tones.krylov.deinit(gpa);
            tones.solo = exec.Pool.init(gpa, context.site.io, 1) catch return error.OutOfMemory;
            errdefer tones.solo.deinit(gpa);

            tones.limits = for (context.circuit.batches) |batch| {
                if (device.layoutOf(device.kindOf(batch)).limits) break true;
            } else false;
            // The step-size planes at zero, with every source at zero: the sources are at the products.
            @memset(tones.point, 0);
            tones.stage.leaveRest(context.circuit, context.layout);
            assembly.linearize(.step_size, context.circuit, context.layout, &tones.stage, tones.point, context.pool, context.width, context.site);
            const still = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * strong);
            defer gpa.free(still);
            @memset(still, 0);
            T.stampLinear(system, context.circuit, tones.stage, &tones.planes, still, context.pool, context.width, context.site);

            tones.takeOrbit(context, orbit);
            tones.blocks();
            tones.sourceScales(system, orbit.mean);
            tones.order = try .init(gpa, context.linear.member.sparse_lu.symbolic, orbit.mean[0], 0, 1, context.accuracy, context.pool);
            errdefer tones.order.deinit(gpa);
            tones.factors = try gpa.alloc(sparse_lu.ComplexNumeric, box.bunches.len);
            errdefer gpa.free(tones.factors);
            var made: usize = 0;
            errdefer for (tones.factors[0..made]) |*factor| factor.deinit(gpa);
            for (tones.factors) |*factor| {
                factor.* = try .init(gpa, 1);
                made += 1;
            }
            const factored = probe.begin(context.site.io, context.site.ledger);
            try alone.each(gpa, context, @intCast(box.bunches.len), &Behind{ .tones = &tones, .gpa = gpa, .mean = orbit.mean }, Behind.factor);
            probe.end(factored, context.site.io, context.site.ledger, context.site.worker, context.site.query, .factor, box.bunches.len);
            return tones;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(tones: *Self, gpa: Allocator) void {
            for (tones.factors) |*factor| factor.deinit(gpa);
            gpa.free(tones.factors);
            tones.order.deinit(gpa);
            tones.solo.deinit(gpa);
            tones.krylov.deinit(gpa);
            tones.planes.deinit(gpa);
            tones.stage.deinit(gpa);
            for (&tones.rows) |*rows| rows.deinit(gpa);
            tones.tasks.deinit(gpa);
            gpa.free(tones.limited);
            gpa.free(tones.block_of.ptr[0 .. 2 * tones.block_of.len]);
            gpa.free(tones.memory);
            tones.* = undefined;
        }

        /// Solves for the harmonics of every unknown, `harmonics`, until the products of `outputs` that are asked for stand or move with the phases alone.
        /// Where the weak tones do not come in at once they come in by a quarter, a half and then whole. Allocates nothing.
        pub fn solve(tones: *Self, context: anytype, outputs: Outputs) Result {
            if (!tones.rounds(context, outputs, 1, true)) {
                @memcpy(tones.harmonics, tones.start);
                _ = for ([_]f64{ 0.25, 0.5, 1 }) |share| {
                    if (!tones.rounds(context, outputs, share, false)) break;
                };
            }
            return tones.result;
        }

        // ---- private ----

        /// The orbit's wave as the products of the strongest tone alone, and its slopes at every row of the box.
        fn takeOrbit(tones: *Self, context: anytype, orbit: *const Balance(T)) void {
            const box, const strong = .{ tones.box, @as(usize, tones.box.phases[0]) };
            tones.box.turn(0);
            const wave = orbit.solution();
            for (0..tones.n) |unknown| for (0..box.rows) |row| {
                @memcpy(tones.values[unknown * box.all + row * strong ..][0..strong], wave[unknown * strong ..][0..strong]);
            };
            @memset(tones.slopes, 0);
            tones.each(context, tones.n, struct {
                fn one(own: *const Self, unknown: usize, room: []f64) void {
                    own.box.project(own.plane(own.values, unknown), own.plane(own.slopes, unknown), own.start[unknown * own.span ..][0..own.span], room);
                }
            }.one);
            @memcpy(tones.harmonics, tones.start);
            for (tones.slots, [2][]const f64{ orbit.planes.jacobian, orbit.planes.capacitance }) |into, from| for (0..into.len / box.all) |slot| for (0..box.rows) |row| {
                @memcpy(into[slot * box.all + row * strong ..][0..strong], from[slot * strong ..][0..strong]);
            };
        }

        /// Numbers the blocks: products whose weak harmonics are the same, or all turned over.
        fn blocks(tones: *Self) void {
            const mixes = tones.box.mixes;
            for (mixes, tones.block_of, 0..) |mix, *block, product| block.* = for (mixes[0..product], tones.block_of[0..product]) |other, known| {
                var turned = other;
                for (&turned) |*k| k.* = -k.*;
                if (std.mem.eql(i16, mix[1..], other[1..]) or std.mem.eql(i16, mix[1..], turned[1..])) break known;
            } else @intCast(product);
        }

        /// The scale of each row: one, and for a source's what a volt of it drives through the orbit's mean at the weak tones, so that its residual counts as
        /// the amperes it makes.
        fn sourceScales(tones: *Self, system: anytype, mean: [2][]f64) void {
            @memset(tones.scale, 1);
            const omega = 2 * std.math.pi * tones.box.axes[1].hertz;
            for (system.source_rows) |row| {
                var drives: f64 = 0;
                const rows = tones.rows[0];
                for (rows.slots[rows.starts[row]..rows.starts[row + 1]], rows.columns[rows.starts[row]..rows.starts[row + 1]]) |slot, node| {
                    if (mean[0][slot] == 0) continue;
                    for ([2]core.pattern.Pattern{ system.conductance.pattern, system.capacitance.pattern }, mean, [2]f64{ 1, omega }) |pattern, values, by| {
                        for (pattern.column_starts[node]..pattern.column_starts[node + 1]) |at| {
                            const other = pattern.row_of[at].index();
                            if (other != node and system.voltage[other]) drives += std.math.pow(f64, by * values[at], 2);
                        }
                    }
                }
                if (drives > 0) tones.scale[row] = @sqrt(drives);
            }
        }

        /// The orbit's mean at the bunches, factored one by one.
        const Behind = struct {
            tones: *Self,
            gpa: Allocator,
            mean: [2][]const f64,

            fn factor(job: *const Behind, context: anytype, bunch: usize) Allocator.Error!void {
                const gpa, const system = .{ job.gpa, context.system };
                const values = try sparse_lu.allocatePlane(gpa, .complex, job.mean[0].len);
                defer sparse_lu.freePlane(gpa, values);
                const omega = job.tones.box.bunches[bunch].omega;
                const points: small_signal.admittance.Points = .{ .point_count = 1, .conductance_slots = @intCast(job.mean[0].len), .conductance = job.mean[0], .capacitance = job.mean[1], .capacitance_slots = system.capacitance_slots };
                small_signal.admittance.fill(points, &.{0}, &.{omega}, values);
                const own = &job.tones.factors[bunch];
                const pivoting: sparse_lu.Pivoting = .{ .relative = context.accuracy.pivrel, .absolute = 0 };
                _ = try sparse_lu.factor(job.tones.order.symbolic(), own, .{ .re = values.re, .im = values.im }, pivoting, gpa, context.pool, context.width);
                if (!own.singular[0]) return;
                // A node that only capacitors hold keeps its charge, whatever the rest does: a trace of them says so.
                const trace = 1e-3 * job.tones.box.omega[1];
                for (system.capacitance_slots, job.mean[1]) |slot, farads| values.re[slot] += trace * farads;
                _ = try sparse_lu.factor(job.tones.order.symbolic(), own, .{ .re = values.re, .im = values.im }, pivoting, gpa, context.pool, context.width);
            }
        };

        /// Newton from `harmonics` on with the weak tones at `share` of theirs, the slopes those of the orbit in the first round where it stands on it. Whether it ends, with
        /// what it reached in `result`.
        fn rounds(tones: *Self, context: anytype, outputs: Outputs, share: f64, on_orbit: bool) bool {
            const result = &tones.result;
            result.converged = false;
            var moved: f64 = 1;
            for (0..rounds_max) |round| {
                result.rounds += 1;
                tones.box.turn(@as(f64, @floatFromInt(round % 3)) / 3);
                const first = on_orbit and round == 0;
                // A limited device stands beside its own volts, and such a round is not the last.
                const whole = first or !tones.evaluate(context, round > 0);
                if (first) @memset(tones.residual, 0);
                for (tones.drives) |drive| {
                    const order = tones.box.weakOrder(drive.product);
                    if (first and order != 1) continue;
                    const by = if (order == 0) 1 else share;
                    tones.residual[drive.row * tones.span + drive.product] -= by * drive.re;
                    tones.residual[drive.row * tones.span + tones.box.mixes.len + drive.product] -= by * drive.im;
                }
                const part = switch (round) {
                    0 => 0.01,
                    1 => 0.1,
                    else => std.math.clamp(5 * ends_at / moved, 0.01, 0.3),
                };
                const left = tones.linear(context, part);
                const loud, const quiet = tones.advance(outputs);
                const move = @max(loud.share, quiet.share);
                if (!std.math.isFinite(move)) return false;
                if (whole and round > 1) {
                    // Newton's square, and what the linear solve left.
                    const ahead = move * @max(left, @min(1, move / moved * move / moved));
                    if (ahead < ends_at and loud.share < told) {
                        result.converged, result.moved = .{ true, .{} };
                        return true;
                    }
                    if ((moved < 0.1 and move > 0.2 * moved) or (round > 3 and move > 0.5 * moved)) {
                        // What is left is the phases', and the mean of two rounds has half of it.
                        for (tones.harmonics, tones.step) |*value, change| value.* -= change / 2;
                        result.converged, result.moved = .{ true, if (loud.share >= told) loud else quiet };
                        return true;
                    }
                }
                moved = if (whole) move else 1;
            }
            return false;
        }

        /// The devices at the box's phases, and the residual of every product without the sources. Whether one of them was limited, as it is from where the wave
        /// stood at that phase before its last `step`; from where it stands for no such.
        fn evaluate(tones: *Self, context: anytype, has_step: bool) bool {
            const box, const system = .{ tones.box, context.system };
            const strong, const all, const n = .{ @as(usize, box.phases[0]), @as(usize, box.all), tones.n };
            // The step at these phases, whose place the currents take afterwards.
            @memset(tones.currents, 0);
            if (has_step and tones.limits) {
                tones.spread(context, tones.step);
                @memcpy(tones.currents, tones.values);
            }
            tones.spread(context, tones.harmonics);
            var limited = false;
            for (0..box.rows) |row| {
                const at = row * strong;
                for (0..n) |unknown| for (tones.point[unknown * strong ..][0..strong], tones.values[unknown * all + at ..][0..strong], tones.currents[unknown * all + at ..][0..strong]) |*value, here, moved| {
                    value.* = here - moved;
                };
                assembly.seedLimits(context.circuit, context.layout, &tones.stage, tones.point, context.pool);
                for (0..n) |unknown| @memcpy(tones.point[unknown * strong ..][0..strong], tones.values[unknown * all + at ..][0..strong]);
                assembly.linearize(.iteration, context.circuit, context.layout, &tones.stage, tones.point, context.pool, context.width, context.site);
                assembly.limitedLanes(context.circuit, context.layout, &tones.stage, tones.limited);
                limited = limited or std.mem.findScalar(bool, tones.limited, true) != null;
                T.assemble(system, tones.stage, &tones.planes, tones.point[0 .. n * strong], context.pool, context.width, context.site);
                T.capacitance(system, &tones.stage, &tones.planes, context.pool, context.width);
                T.charges(system, &tones.stage, &tones.planes, tones.point[0 .. n * strong], tones.point_charge, context.pool, context.width);
                for ([_][]f64{ tones.currents, tones.charges, tones.slots[0], tones.slots[1] }, [_][]const f64{ tones.planes.residual, tones.point_charge, tones.planes.jacobian, tones.planes.capacitance }) |into, from| {
                    for (0..into.len / all) |entry| @memcpy(into[entry * all + at ..][0..strong], from[entry * strong ..][0..strong]);
                }
            }
            tones.result.evaluated += box.all;
            const projected = probe.begin(context.site.io, context.site.ledger);
            tones.each(context, n, struct {
                fn one(own: *const Self, row: usize, whole: []f64) void {
                    var room = whole;
                    const by = take(&room, own.box.all);
                    const both = [2][]f64{ take(&room, own.span), take(&room, own.span) };
                    for (own.rows, own.slots, [2][]const f64{ own.currents, own.charges }, both) |rows, slots, samples, into| {
                        rows.times(row, slots, own.slopes, by);
                        own.box.project(own.plane(samples, row), by, into, room);
                    }
                    own.withRates(both, own.residual[row * own.span ..][0..own.span]);
                }
            }.one);
            probe.end(projected, context.site.io, context.site.ledger, context.site.worker, context.site.query, .assemble, n * box.all);
            return limited;
        }

        /// `values` and `slopes`, those of the wave `harmonics` at the phases.
        fn spread(tones: *Self, context: anytype, harmonics: []const f64) void {
            const Wave = struct { tones: *const Self, harmonics: []const f64 };
            const wave: Wave = .{ .tones = tones, .harmonics = harmonics };
            over(context.pool, tones.rooms, tones.room, tones.n, &wave, struct {
                fn one(own: *const Wave, unknown: usize, room: []f64) void {
                    const of = own.tones;
                    const from = own.harmonics[unknown * of.span ..][0..of.span];
                    of.box.waves(.value, from, of.plane(of.values, unknown), room);
                    of.box.waves(.slope, from, of.plane(of.slopes, unknown), room);
                }
            }.one);
        }

        /// Solves `J dY = -R` into `step` until `part` of the weighed residual is left, and returns what part is.
        fn linear(tones: *Self, context: anytype, part: f64) f64 {
            const site = context.site;
            const solved = probe.begin(site.io, site.ledger);
            tones.weigh();
            const krylov = &tones.krylov;
            const size = tones.weighed(tones.residual, tones.image, -1);
            const tolerance = part * size;
            @memset(tones.step, 0);
            if (!(tolerance > 0) or !std.math.isFinite(tolerance)) {
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 0);
                return if (size == 0) 0 else size;
            }
            for (tones.image) |*value| value.* /= tolerance;
            krylov.start(tones.image, context.pool, context.width);
            var j: u16 = 0;
            while (krylov.running()) : (j += 1) {
                tones.behind(context, krylov.vector(j), krylov.direction(j));
                tones.apply(context, krylov.direction(j), tones.residual);
                _ = tones.weighed(tones.residual, tones.image, 1 / tolerance);
                krylov.arnoldi(j, tones.image, context.pool, context.width);
            }
            krylov.combine(tones.step, context.pool, context.width);
            tones.result.steps += krylov.steps[0];
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, krylov.steps[0]);
            return krylov.estimate[0] * part;
        }

        /// The weight of each product by the residual of its block: what is above the third order, which nobody asks for, by no less than the smallest of those below.
        fn weigh(tones: *Self) void {
            const box, const count = .{ tones.box, tones.box.mixes.len };
            const sizes = tones.rooms[0..count];
            @memset(sizes, 0);
            for (0..tones.n) |row| for (tones.block_of, tones.residual[row * tones.span ..][0..count], tones.residual[row * tones.span + count ..][0..count], 0..) |block, re, im, product| {
                sizes[block] += pairOf(product) * (re * re + im * im) * tones.scale[row] * tones.scale[row];
            };
            var top: f64 = 0;
            for (sizes) |*size| {
                size.* = @sqrt(size.*);
                top = @max(top, size.*);
            }
            var low = top;
            for (tones.block_of, 0..) |block, product| {
                const order = box.weakOrder(product);
                if (order > 0 and order <= order_asked and sizes[block] > 1e-9 * top) low = @min(low, sizes[block]);
            }
            if (top == 0) return @memset(tones.weight, 1);
            for (tones.weight, tones.block_of, 0..) |*weight, block, product| {
                weight.* = @sqrt(pairOf(product)) / @max(sizes[block], 1e-9 * top, if (box.weakOrder(product) > order_asked) low else 0);
            }
        }

        /// `out`, the residual `in` weighed and times `by`; and its size.
        fn weighed(tones: *const Self, in: []const f64, out: []f64, by: f64) f64 {
            var sum: f64 = 0;
            for (0..tones.n) |row| for ([2]usize{ 0, tones.box.mixes.len }) |half| {
                for (tones.weight, in[row * tones.span + half ..][0..tones.weight.len], out[row * tones.span + half ..][0..tones.weight.len]) |weight, value, *into| {
                    into.* = by * tones.scale[row] * weight * value;
                    sum += into.* * into.*;
                }
            };
            return @sqrt(sum);
        }

        /// `out`, the orbit's mean's answer to the weighed residual `in`: every product on its bunch's factor. One with next to nothing in it is not solved.
        fn behind(tones: *Self, context: anytype, in: []const f64, out: []f64) void {
            const box, const count = .{ tones.box, tones.box.mixes.len };
            const sizes = tones.rooms[0..count];
            @memset(sizes, 0);
            for (0..tones.n) |row| for (sizes, in[row * tones.span ..][0..count], in[row * tones.span + count ..][0..count]) |*size, re, im| {
                size.* += (re * re + im * im) / (tones.scale[row] * tones.scale[row]);
            };
            var top: f64 = 0;
            for (sizes, tones.weight) |*size, weight| {
                size.* /= weight * weight;
                top = @max(top, size.*);
            }
            var next: u32 = 0;
            tones.tasks.clearRetainingCapacity();
            for (box.bunches, 0..) |bunch, index| {
                for (bunch.first..bunch.end) |product| if (sizes[product] > 1e-24 * top) {
                    const last = if (tones.tasks.items.len > 0) &tones.tasks.items[tones.tasks.items.len - 1] else null;
                    if (last == null or last.?.bunch != index or last.?.count == lanes) tones.tasks.appendAssumeCapacity(.{ .bunch = @intCast(index), .first = next, .count = 1 }) else last.?.count += 1;
                    tones.live[next] = @intCast(product);
                    next += 1;
                };
            }
            tones.result.solves += next;
            @memset(out, 0);
            const Shared = struct { tones: *Self, in: []const f64, out: []f64, width: exec.Width };
            context.pool.run(@intCast(tones.tasks.items.len), &Shared{ .tones = tones, .in = in, .out = out, .width = context.width }, struct {
                fn one(shared: *const Shared, index: u32, worker: u32) void {
                    const own, const task = .{ shared.tones, shared.tones.tasks.items[index] };
                    const size, const products = .{ own.n * task.count, own.live[task.first..][0..task.count] };
                    var room = own.rooms[worker * own.room ..][0..own.room];
                    const sides: Split([]f64) = .{ .re = take(&room, size), .im = take(&room, size) };
                    const work: Split([]f64) = .{ .re = take(&room, size), .im = take(&room, size) };
                    const half = own.box.mixes.len;
                    for (0..own.n) |row| for (products, 0..) |product, lane| {
                        const by = 1 / (own.weight[product] * own.scale[row]);
                        sides.re[row * task.count + lane] = by * shared.in[row * own.span + product];
                        sides.im[row * task.count + lane] = by * shared.in[row * own.span + half + product];
                    };
                    // One without a factor stays as it is: a preconditioner may live with that.
                    _ = sparse_lu.solveShared(&own.factors[task.bunch], sides, work, task.count, &own.solo, shared.width);
                    for (0..own.n) |row| for (products, 0..) |product, lane| {
                        shared.out[row * own.span + product] = sides.re[row * task.count + lane];
                        shared.out[row * own.span + half + product] = sides.im[row * task.count + lane];
                    };
                }
            }.one);
        }

        /// `out = J in`: the projection of the products with the slopes at the phases, and of their derivative along the last axis.
        fn apply(tones: *Self, context: anytype, in: []const f64, out: []f64) void {
            tones.spread(context, in);
            const Product = struct { tones: *const Self, out: []f64 };
            over(context.pool, tones.rooms, tones.room, tones.n, &Product{ .tones = tones, .out = out }, struct {
                fn one(shared: *const Product, row: usize, whole: []f64) void {
                    const own = shared.tones;
                    var room = whole;
                    const made, const sloped = .{ take(&room, own.box.all), take(&room, own.box.all) };
                    const both = [2][]f64{ take(&room, own.span), take(&room, own.span) };
                    for (own.rows, own.slots, both) |rows, slots, into| {
                        @memset(made, 0);
                        @memset(sloped, 0);
                        for (rows.slots[rows.starts[row]..rows.starts[row + 1]], rows.columns[rows.starts[row]..rows.starts[row + 1]]) |slot, column| {
                            own.times(own.plane(slots, slot), own.plane(own.values, column), own.plane(own.slopes, column), made, sloped);
                        }
                        own.box.project(made, sloped, into, room);
                    }
                    own.withRates(both, shared.out[row * own.span ..][0..own.span]);
                }
            }.one);
        }

        /// Adds `g a` to `made`, and its derivative along the last axis, `g b + g' a`, to `sloped`: `b` that of `a`, and `g'` by the values of `g` at all phases of that axis,
        /// which lie in the first cache by then.
        fn times(tones: *const Self, g: []const f64, a: []const f64, b: []const f64, made: []f64, sloped: []f64) void {
            const count: usize = tones.box.phases[tones.box.count - 1];
            const inner = g.len / count;
            var at: usize = 0;
            inline for (.{ 8, 1 }) |width| {
                const F = core.lanes.Lanes(f64, width);
                while (at + width <= inner) : (at += width) for (0..count) |to| {
                    var slope = F.splat(0);
                    for (tones.box.derivative[to * count ..][0..count], 0..) |by, from| slope += F.splat(by) * F.load(g, from * inner + at);
                    const place = to * inner + at;
                    const value, const wave = .{ F.load(g, place), F.load(a, place) };
                    F.store(made, place, F.load(made, place) + value * wave);
                    F.store(sloped, place, F.load(sloped, place) + value * F.load(b, place) + slope * wave);
                };
            }
        }

        /// `out`, currents and the rates of charges: `I_k + j (k.w) Q_k`.
        fn withRates(tones: *const Self, both: [2][]f64, out: []f64) void {
            const half = tones.box.mixes.len;
            for (tones.box.omega, 0..) |omega, product| {
                out[product] = both[0][product] - omega * both[1][half + product];
                out[half + product] = both[0][half + product] + omega * both[1][product];
            }
        }

        /// Takes the step, and returns what it moves the most of `outputs`, as a share of itself: of the products above `loud` of their output's largest, and of all others
        /// down to `faint`, where one below that counts as if it stood there.
        fn advance(tones: *Self, outputs: Outputs) [2]Moved {
            for (tones.harmonics, tones.step) |*value, change| value.* += change;
            const box, const half = .{ tones.box, tones.box.mixes.len };
            var most: [2]Moved = @splat(.{});
            for (outputs.unknowns) |output| {
                const own, const change = .{ tones.harmonics[output.index() * tones.span ..][0..tones.span], tones.step[output.index() * tones.span ..][0..tones.span] };
                var largest: f64 = 0;
                for (1..half) |product| if (isAsked(box, product)) {
                    largest = @max(largest, std.math.hypot(own[product], own[half + product]));
                };
                if (!(largest > outputs.least)) continue;
                for (1..half) |product| if (isAsked(box, product)) {
                    const size = std.math.hypot(own[product], own[half + product]);
                    const share = std.math.hypot(change[product], change[half + product]) / @max(size, faint * largest);
                    const into = &most[@intFromBool(size < loud_from * largest)];
                    if (!(share <= into.share)) into.* = .{ .share = share, .unknown = output, .product = @intCast(product) };
                };
            }
            return most;
        }

        /// Entry `entry` of a plane of phases.
        fn plane(tones: *const Self, values: anytype, entry: usize) @TypeOf(values) {
            return values[entry * tones.box.all ..][0..tones.box.all];
        }

        fn each(tones: *Self, context: anytype, entries: usize, comptime one: anytype) void {
            over(context.pool, tones.rooms, tones.room, entries, tones, one);
        }
    };
}

// ---- private ----

/// How often a product of the half that is kept stands in the whole box.
fn pairOf(product: usize) f64 {
    return if (product == 0) 1 else 2;
}

/// Whether anybody looks at `product`.
fn isAsked(box: *const Box, product: usize) bool {
    return @abs(box.mixes[product][0]) <= order_asked and box.weakOrder(product) <= order_asked;
}

/// Calls `one(context, entry, room)` for every entry, some at a time, `room` the worker's own part of `rooms`: an entry reads none that another writes.
fn over(pool: *exec.Pool, rooms: []f64, room: usize, entries: usize, context: anytype, comptime one: anytype) void {
    const Shared = struct { rooms: []f64, each: usize, entries: usize, context: @TypeOf(context) };
    const shared: Shared = .{ .rooms = rooms, .each = room, .entries = entries, .context = context };
    pool.run(@intCast(@divCeil(entries, stretch)), &shared, struct {
        fn chunk(of: *const Shared, index: u32, worker: u32) void {
            const first = index * @as(usize, stretch);
            for (first..@min(of.entries, first + stretch)) |entry| one(of.context, entry, of.rooms[worker * of.each ..][0..of.each]);
        }
    }.chunk);
}
