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
//! - `pub const Order = struct`: the tones in the order of the axes.
//! - `pub const Published = struct`: a steady state as its analysis gives it.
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
const probe = @import("probe");
const matrix = @import("matrix");
const Balance = @import("balance.zig").Balance;
const Bends = @import("tones_asleep.zig").Bends;
const Phases = @import("phases.zig").Phases;
const bunches = @import("bunches.zig");
const boxes = @import("steady").box;
const Box = boxes.Box;
const Mix = boxes.Mix;
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// The tones as a box's axes have them: the strongest first, and the others by their harmonics, so that the last, whose slopes are samples, has the most.
pub const Order = struct {
    tone_of: [boxes.axes_max]u8,
    count: u8,

    /// The order of tones of `harmonics` harmonics each.
    pub fn init(harmonics: []const u16, strongest: usize) Order {
        var order: Order = .{ .tone_of = @splat(0), .count = @intCast(harmonics.len) };
        for (order.tone_of[0..harmonics.len], 0..) |*tone, at| tone.* = @intCast(at);
        std.mem.swap(u8, &order.tone_of[0], &order.tone_of[strongest]);
        std.mem.sort(u8, order.tone_of[1..harmonics.len], harmonics, struct {
            fn fewer(of: []const u16, a: u8, b: u8) bool {
                return if (of[a] != of[b]) of[a] < of[b] else a < b;
            }
        }.fewer);
        return order;
    }

    /// The box of `tones`, in hertz. Caller owns it.
    pub fn box(order: Order, gpa: Allocator, tones: []const f64, harmonics: []const u16, last: boxes.Last) Allocator.Error!Box {
        var axes: [boxes.axes_max]boxes.Axis = undefined;
        for (axes[0..order.count], order.tone_of[0..order.count]) |*axis, tone| axis.* = .{ .hertz = tones[tone], .harmonics = harmonics[tone] };
        return .init(gpa, axes[0..order.count], last);
    }

    /// A product of the box by its harmonic of each tone, and back.
    pub fn byTone(order: Order, mix: Mix) Mix {
        var other: Mix = @splat(0);
        for (order.tone_of[0..order.count], mix[0..order.count]) |tone, k| other[tone] = k;
        return other;
    }
    pub fn byAxis(order: Order, mix: Mix) Mix {
        var other: Mix = @splat(0);
        for (order.tone_of[0..order.count], other[0..order.count]) |tone, *k| k.* = mix[tone];
        return other;
    }
};

/// A steady state as `qpss` publishes it, a point a product: its frequency, its harmonic of each of `count` tones, where it is not settled (`Tones.unsettled`) and every unknown,
/// two numbers each.
pub const Published = struct {
    points: []const f64,
    count: usize,
    n: usize,

    /// The numbers of a point.
    pub fn stride(count: usize, n: usize) usize {
        return 2 * (leading(count) + n);
    }

    /// The columns before the unknowns.
    pub fn leading(count: usize) usize {
        return 2 + count;
    }

    /// The product of a point, by its harmonic of each tone.
    fn mixOf(published: Published, point: []const f64) Mix {
        var mix: Mix = @splat(0);
        for (mix[0..published.count], 1..) |*k, column| k.* = @intFromFloat(point[2 * column]);
        return mix;
    }

    /// The order of the tones whose first harmonics move some unknown that is `voltage` the most: as the solve had it, but where two are as strong.
    pub fn orderOf(published: Published, harmonics: []const u16, voltage: []const bool) Order {
        var largest: [boxes.axes_max]f64 = @splat(0);
        var rows = std.mem.window(f64, published.points, stride(published.count, published.n), stride(published.count, published.n));
        while (rows.next()) |point| {
            const mix = published.mixOf(point);
            for (largest[0..published.count], 0..) |*most, tone| {
                var first: Mix = @splat(0);
                first[tone] = 1;
                if (!std.meta.eql(mix, first)) continue;
                for (voltage, leading(published.count)..) |is, column| if (is) {
                    most.* = @max(most.*, std.math.hypot(point[2 * column], point[2 * column + 1]));
                };
            }
        }
        return .init(harmonics, std.mem.findMax(f64, largest[0..published.count]));
    }

    /// Every unknown's harmonics at the products of `box`, `2 H` numbers each, which has at least as many of each tone; none where the state has no such product.
    pub fn into(published: Published, order: Order, box: *const Box, harmonics: []f64) void {
        const half = box.mixes.len;
        @memset(harmonics, 0);
        var rows = std.mem.window(f64, published.points, stride(published.count, published.n), stride(published.count, published.n));
        while (rows.next()) |point| {
            const mix = order.byAxis(published.mixOf(point));
            const product = box.find(mix).?;
            const sign: f64 = if (std.meta.eql(box.mixes[product], mix)) 1 else -1;
            for (0..published.n) |unknown| {
                const own = point[2 * (leading(published.count) + unknown) ..][0..2];
                harmonics[unknown * 2 * half + product], harmonics[(unknown * 2 + 1) * half + product] = .{ own[0], sign * own[1] };
            }
        }
    }
};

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
/// Above this share of the largest a product counts as loud. What a round moves may be the last of Newton's or the phases' own, which no round takes away: where it still moves a
/// loud one by `doubted`, another round says which. What the phases move of a loud one by `told` or more is told; of the others `Tones.unsettled` says.
const loud_from = 1e-4;
const doubted = 1e-2;
pub const told = 5e-3;
/// A solve ends where the next round would still find less than `reltol`, and less than this share whatever that is.
const ends_most = 1e-3;
/// A product is settled whose next move, as the last two foretell it, is under this share of it.
const settled = 1e-2;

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
/// the pool, the width and the site.
pub fn Tones(comptime T: type) type {
    return struct {
        box: *Box,
        drives: []const Drive,
        phases: Phases(T),
        /// The orbit's mean at each bunch of products.
        behind: bunches.Bunches,
        n: usize,
        /// Reals of an unknown's products: the real parts of all, then the imaginary ones.
        span: usize,
        memory: []align(64) f64,
        /// The wave, the orbit it starts from, a round's residual and step, and what the operator makes of a direction: `span` numbers an unknown.
        harmonics: []f64,
        start: []f64,
        residual: []f64,
        step: []f64,
        image: []f64,
        /// What a residual is weighed by: of a product, by the block of its weak harmonics; of a row that says a source's volts, by what a volt there drives.
        weight: []f64,
        scale: []f64,
        sizes: []f64,
        block_of: []u32,
        /// What the last round moved of each product of each output, and of each product the loudest output where it is not settled yet, as a share of that one's largest.
        before: []f64,
        unsettled: []f64,
        krylov: matrix.gmres.Space,
        result: Result,

        const Self = @This();

        /// Allocates the planes, and takes from `orbit`, the strongest tone alone solved on the box's first axis, its wave, its slopes and their mean, which is
        /// factored. `box` and `drives` must outlive it. Caller owns it and must `deinit` it with `gpa`. Errors: `OutOfMemory`, with nothing left allocated.
        pub fn init(gpa: Allocator, context: anytype, box: *Box, drives: []const Drive, orbit: *const Balance(T)) Allocator.Error!Self {
            const n: usize = context.system.unknown_count;
            const count = box.mixes.len;
            const plane = 2 * n * count;
            assert(orbit.sample_count == box.phases[0]);
            const memory = try gpa.alignedAlloc(f64, .@"64", 5 * plane + 3 * count + n + n * count);
            errdefer gpa.free(memory);
            const block_of = try gpa.alloc(u32, count);
            errdefer gpa.free(block_of);
            var phases: Phases(T) = try .init(gpa, context, box, bunches.roomOf(n));
            errdefer phases.deinit(gpa);
            var behind: bunches.Bunches = try .init(gpa, context, count, orbit.mean[0]);
            errdefer behind.deinit(gpa);
            const factored = probe.begin(context.site.io, context.site.ledger);
            try behind.factor(gpa, context, orbit.mean, box.omega);
            probe.end(factored, context.site.io, context.site.ledger, context.site.worker, context.site.query, .factor, behind.ends.items.len);
            var rest: []f64 = memory;
            var tones: Self = .{
                .box = box,
                .drives = drives,
                .phases = phases,
                .behind = behind,
                .n = n,
                .span = 2 * count,
                .memory = memory,
                .harmonics = take(&rest, plane),
                .start = take(&rest, plane),
                .residual = take(&rest, plane),
                .step = take(&rest, plane),
                .image = take(&rest, plane),
                .weight = take(&rest, count),
                .sizes = take(&rest, count),
                .unsettled = take(&rest, count),
                .before = take(&rest, n * count),
                .scale = rest,
                .block_of = block_of,
                .krylov = try .init(gpa, @intCast(plane), depth, 1),
                .result = .{},
            };
            tones.takeOrbit(context, orbit);
            tones.blocks();
            tones.sourceScales(context.system, orbit.mean);
            return tones;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(tones: *Self, gpa: Allocator) void {
            tones.krylov.deinit(gpa);
            tones.behind.deinit(gpa);
            tones.phases.deinit(gpa);
            gpa.free(tones.block_of);
            gpa.free(tones.memory);
            tones.* = undefined;
        }

        /// Solves for the harmonics of every unknown, `harmonics`, until the products of `outputs` that are asked for stand or move with the phases alone.
        /// Where the weak tones do not come in at once they come in by a quarter, a half and then whole. Allocates nothing.
        pub fn solve(tones: *Self, gpa: Allocator, context: anytype, outputs: Outputs) Allocator.Error!Result {
            if (!try tones.rounds(gpa, context, outputs, 1, true)) {
                @memcpy(tones.harmonics, tones.start);
                for ([_]f64{ 0.25, 0.5, 1 }) |share| if (!try tones.rounds(gpa, context, outputs, share, false)) break;
            }
            return tones.result;
        }

        // ---- private ----

        /// The orbit's wave as the products of the strongest tone alone, and its slopes at every row of the box.
        fn takeOrbit(tones: *Self, context: anytype, orbit: *const Balance(T)) void {
            const phases, const box, const strong = .{ &tones.phases, tones.box, @as(usize, tones.box.phases[0]) };
            box.turn(0);
            for ([_][]f64{ phases.values, phases.slots[0], phases.slots[1] }, [_][]const f64{ orbit.solution(), orbit.planes.jacobian, orbit.planes.capacitance }) |into, from| {
                for (0..into.len / box.all) |entry| for (0..box.rows) |row| {
                    @memcpy(into[entry * box.all + row * strong ..][0..strong], from[entry * strong ..][0..strong]);
                };
            }
            @memset(phases.slopes, 0);
            phases.each(context.pool, tones, struct {
                fn one(own: *const Self, unknown: usize, room: []f64) void {
                    own.box.project(own.phases.at(own.phases.values, unknown), own.phases.at(own.phases.slopes, unknown), own.start[unknown * own.span ..][0..own.span], room);
                }
            }.one);
            @memcpy(tones.harmonics, tones.start);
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
                const rows = tones.phases.rows[0];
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

        /// Newton from `harmonics` on with the weak tones at `share` of theirs, the slopes those of the orbit in the first round where it stands on it. Whether it ends, with
        /// what it reached in `result`.
        fn rounds(tones: *Self, gpa: Allocator, context: anytype, outputs: Outputs, share: f64, on_orbit: bool) Allocator.Error!bool {
            const result = &tones.result;
            result.converged = false;
            const ends_at = @min(ends_most, context.accuracy.reltol);
            var moved: [2]f64 = @splat(1);
            for (0..rounds_max) |round| {
                result.rounds += 1;
                tones.box.turn(@as(f64, @floatFromInt(round % 3)) / 3);
                const first = on_orbit and round == 0;
                // A limited device stands beside its own volts, and such a round is not the last.
                const looks = round == 1 and tones.phases.asleep == null;
                var bends: Bends = if (looks) try .init(gpa, context.circuit, context.layout, tones.box, tones.n) else undefined;
                defer if (looks) bends.deinit(gpa);
                if (looks) tones.phases.bends = &bends;
                const whole = first or !tones.phases.evaluate(context, tones.harmonics, if (round > 0) tones.step else null, tones.residual);
                if (first) @memset(tones.residual, 0) else if (tones.phases.asleep) |*asleep| {
                    const devices: f64 = @floatFromInt(asleep.devices[0] + asleep.devices[1]);
                    result.evaluated += @intFromFloat((@as(f64, @floatFromInt(asleep.devices[0] * tones.box.all + asleep.devices[1] * asleep.each))) / devices);
                } else result.evaluated += tones.box.all;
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
                    else => std.math.clamp(5 * ends_at / @max(moved[0], moved[1]), std.math.clamp(10 * ends_at, 1e-4, 0.01), 0.3),
                };
                const left = tones.linear(context, part);
                if (looks) {
                    // What this round's slopes were is what it is solved with: from the next one on they sleep.
                    tones.phases.bends = null;
                    tones.phases.asleep = try .init(gpa, context.circuit, context.layout, context.system, tones.box, &bends, &tones.phases.stage, tones.phases.rows);
                }
                const loud, const quiet = tones.advance(outputs, left);
                if (!std.math.isFinite(loud.share + quiet.share)) return false;
                // Each of the two is at its end where Newton's square and what the linear solve left are small enough ahead, or where what is left is the phases'.
                var ends = whole and round > 1;
                var turns: [2]bool = undefined;
                for ([2]f64{ loud.share, quiet.share }, &moved, &turns) |move, *last, *turning| {
                    const ahead = move * @max(left, @min(1, move / last.* * move / last.*));
                    // What the last linear solve left moves too, and is not the phases': under a `reltol` that asks for it, it goes first.
                    turning.* = ((last.* < 0.1 and move > 0.2 * last.*) or (round > 3 and move > 0.5 * last.*)) and (round > 4 or left * @min(move, 0.5) < 6 * ends_at);
                    ends = ends and (ahead < ends_at or turning.*);
                    last.* = if (whole) move else 1;
                }
                if (ends and (turns[0] or loud.share < doubted)) {
                    // The mean of two rounds has half of what the phases move.
                    if (turns[0] or turns[1]) for (tones.harmonics, tones.step) |*value, change| {
                        value.* -= change / 2;
                    };
                    result.converged, result.moved = .{ true, if (turns[0]) loud else .{} };
                    return true;
                }
            }
            return false;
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
                tones.preconditioned(context, krylov.vector(j), krylov.direction(j));
                tones.phases.apply(context, krylov.direction(j), tones.residual);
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
            const sizes = tones.sizes;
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

        /// `out`, the orbit's mean's answer to the weighed residual `in`.
        fn preconditioned(tones: *Self, context: anytype, in: []const f64, out: []f64) void {
            const count = tones.weight.len;
            for (0..tones.n) |row| for ([2]usize{ 0, count }) |half| {
                for (out[row * tones.span + half ..][0..count], in[row * tones.span + half ..][0..count], tones.weight) |*into, value, weight| into.* = value / (weight * tones.scale[row]);
            };
            tones.result.solves += tones.behind.answer(context, .forward, out, tones.phases.rooms, tones.phases.room);
        }

        /// Takes the step, and returns what it moves the most of `outputs`, as a share of itself: of the products above `loud` of their output's largest, and of all others
        /// down to `faint`, where one below that counts as if it stood there.
        /// And notes of each product the loudest output, as a share of its largest, at which it is not `settled`: where the next round would move it as this one did, by the same
        /// share of the one before, or by what the linear solve has `left`.
        fn advance(tones: *Self, outputs: Outputs, left: f64) [2]Moved {
            for (tones.harmonics, tones.step) |*value, change| value.* += change;
            @memset(tones.unsettled, 0);
            const box, const half = .{ tones.box, tones.box.mixes.len };
            var most: [2]Moved = @splat(.{});
            for (outputs.unknowns, 0..) |output, at| {
                const own, const change = .{ tones.harmonics[output.index() * tones.span ..][0..tones.span], tones.step[output.index() * tones.span ..][0..tones.span] };
                var largest: f64 = 0;
                for (1..half) |product| if (isAsked(box, product)) {
                    largest = @max(largest, std.math.hypot(own[product], own[half + product]));
                };
                if (!(largest > outputs.least)) continue;
                const still = @abs(change[0]) / @max(largest, @abs(own[0]));
                if (!(still <= most[0].share)) most[0] = .{ .share = still, .unknown = output, .product = 0 };
                for (1..half, tones.before[at * half + 1 ..][0 .. half - 1]) |product, *last| {
                    const size = std.math.hypot(own[product], own[half + product]);
                    const by = std.math.hypot(change[product], change[half + product]);
                    const next = by * std.math.clamp(by / last.*, left, 1);
                    last.* = by;
                    if (!(next <= settled * size)) tones.unsettled[product] = @max(tones.unsettled[product], size / largest);
                    if (!isAsked(box, product)) continue;
                    const share = by / @max(size, faint * largest);
                    const into = &most[@intFromBool(size < loud_from * largest)];
                    if (!(share <= into.share)) into.* = .{ .share = share, .unknown = output, .product = @intCast(product) };
                }
            }
            return most;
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
