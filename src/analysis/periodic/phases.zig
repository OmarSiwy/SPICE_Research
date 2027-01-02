//! A circuit at the phases of a box of several tones (`steady.box`): a circuit and the harmonics of every unknown in; the devices' currents, charges and
//! slopes at each phase, their projection onto the products, and the products of the linearised circuit with a wave, out. The devices are evaluated a row of the
//! strongest tone's phases at a time, whatever the box, and what they stage goes with the row: what stays is the matrix's slots at every phase.
//! A product needs the slopes' own derivative along the last axis, `d(G v)/dp = G v' + G' v`. `G'` is no plane: it is made of the values at all phases of that
//! axis, which are in the first cache when `G` is read.
//! Cites: as `steady.box`; docs/DECISIONS.md P36.
//!
//! Contents:
//! - `pub fn Phases(comptime T: type) type`: a circuit on technique `T` at the phases of a box.
//!     - `pub fn init(gpa: Allocator, context: anytype, box: *Box, least: usize) Allocator.Error!Self`
//!     - `pub fn deinit(phases: *Self, gpa: Allocator) void`
//!     - `pub fn at(phases: *const Self, plane: anytype, entry: usize) @TypeOf(plane)`
//!     - `pub fn evaluate(phases: *Self, context: anytype, harmonics: []const f64, step: ?[]const f64, out: []f64) bool`
//!     - `pub fn spread(phases: *Self, context: anytype, harmonics: []const f64) void`
//!     - `pub fn apply(phases: *Self, context: anytype, in: []const f64, out: []f64) void`
//!     - `pub fn split(phases: *Self, context: anytype, in: []const f64, parts: [2][]f64) void`
//!     - `pub fn transposed(phases: *Self, context: anytype, part: u1, columns: *const Rows, in: []const f64, out: []f64) void`
//!     - `pub fn each(phases: *const Self, pool: *exec.Pool, context: anytype, comptime one: anytype) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const assembly = @import("assembly");
const Rows = @import("rows.zig").Rows;
const tones_asleep = @import("tones_asleep.zig");
const Box = @import("steady").box.Box;

/// The entries a worker takes at a time: some 30 us of a mixer's.
const stretch = 16;

/// A circuit on technique `T` at the phases of a box. `context` names the circuit, its layout, the system, the accuracy options, the pool, the width and the site, the
/// same at each call. A plane has an entry's values side by side: `span` numbers of its products, or `P` of its phases.
pub fn Phases(comptime T: type) type {
    return struct {
        box: *Box,
        n: usize,
        /// Reals of an entry's products.
        span: usize,
        memory: []align(64) f64,
        /// At the phases: a wave and its slope along the last axis; the currents and the charges there.
        values: []f64,
        slopes: []f64,
        currents: []f64,
        charges: []f64,
        /// `G` and `C` at the phases, `[slot * P + phase]`, and by rows.
        slots: [2][]f64,
        rows: [2]Rows,
        stage: assembly.Stage,
        planes: T.Planes,
        point: []f64,
        point_charge: []f64,
        limited: []bool,
        /// Whether some model limits its own volts.
        limits: bool,
        /// The devices that sleep along the last axis, once it is seen which do; and that look, while it is taken.
        asleep: ?tones_asleep.Asleep = null,
        bends: ?*tones_asleep.Bends = null,
        /// A worker's own, `room` values each.
        rooms: []f64,
        room: usize,

        const Self = @This();

        /// Allocates the planes of `box`, with a room of `least` values at the least for each worker, and stamps what no wave moves. `box` must outlive them. Caller owns
        /// them and must `deinit` them with `gpa`. Errors: `OutOfMemory`, with nothing left allocated.
        pub fn init(gpa: Allocator, context: anytype, box: *Box, least: usize) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const strong: u32 = box.phases[0];
            const all: usize = box.all;
            const counts = [2]usize{ system.conductance.pattern.slotCount(), system.capacitance.pattern.slotCount() };
            var phases: Self = undefined;
            phases.asleep, phases.bends = .{ null, null };
            phases.box, phases.n, phases.span = .{ box, n, 2 * box.mixes.len };
            phases.room = @max(box.room + 4 * all + 3 * phases.span, least);
            const sources = context.circuit.voltage_sources.volts.len;
            phases.memory = try gpa.alignedAlloc(f64, .@"64", (4 * n + counts[0] + counts[1]) * all + (2 * n + 1 + sources) * strong + phases.room * context.pool.workerCount());
            errdefer gpa.free(phases.memory);
            var rest: []f64 = phases.memory;
            inline for (.{ "values", "slopes", "currents", "charges" }) |field| @field(phases, field) = take(&rest, n * all);
            for (&phases.slots, counts) |*slots, count| slots.* = take(&rest, count * all);
            phases.point, phases.point_charge = .{ take(&rest, (n + 1) * strong), take(&rest, n * strong) };
            const still = take(&rest, sources * strong);
            phases.rooms = rest;
            phases.limited = try gpa.alloc(bool, strong);
            errdefer gpa.free(phases.limited);
            phases.rows[0] = try .init(gpa, system.conductance.pattern);
            errdefer phases.rows[0].deinit(gpa);
            phases.rows[1] = try .init(gpa, system.capacitance.pattern);
            errdefer phases.rows[1].deinit(gpa);
            phases.stage = try .init(gpa, context.circuit, context.layout, strong, .none);
            errdefer phases.stage.deinit(gpa);
            phases.planes = try .init(gpa, system, strong);
            phases.limits = for (context.circuit.batches) |batch| {
                if (device.layoutOf(device.kindOf(batch)).limits) break true;
            } else false;

            // The step-size planes at zero, with every source at zero: what the sources give stands at the products.
            @memset(phases.point, 0);
            @memset(still, 0);
            phases.stage.leaveRest(context.circuit, context.layout);
            assembly.linearize(.step_size, context.circuit, context.layout, &phases.stage, phases.point, context.pool, context.width, context.site);
            T.stampLinear(system, context.circuit, phases.stage, &phases.planes, still, context.pool, context.width, context.site);
            return phases;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(phases: *Self, gpa: Allocator) void {
            if (phases.asleep) |*asleep| asleep.deinit(gpa);
            phases.planes.deinit(gpa);
            phases.stage.deinit(gpa);
            for (&phases.rows) |*rows| rows.deinit(gpa);
            gpa.free(phases.limited);
            gpa.free(phases.memory);
            phases.* = undefined;
        }

        /// Entry `entry` of a plane of phases.
        pub fn at(phases: *const Self, plane: anytype, entry: usize) @TypeOf(plane) {
            return plane[entry * phases.box.all ..][0..phases.box.all];
        }

        /// The devices at the phases of the wave `harmonics`, and in `out` what every row's currents and rates of charges come to at each product, with every source at zero.
        /// Whether a device was limited, as it is from where the wave stood at that phase before its last `step`; from where it stands for none.
        pub fn evaluate(phases: *Self, context: anytype, harmonics: []const f64, step: ?[]const f64, out: []f64) bool {
            const box, const system = .{ phases.box, context.system };
            const strong, const all, const n = .{ @as(usize, box.phases[0]), @as(usize, box.all), phases.n };
            // The step at these phases, whose place the currents take afterwards.
            @memset(phases.currents, 0);
            if (phases.limits) if (step) |last| {
                phases.spread(context, last);
                @memcpy(phases.currents, phases.values);
            };
            phases.spread(context, harmonics);
            if (phases.bends) |bends| bends.begin(box, phases.values);
            if (phases.asleep) |*asleep| asleep.evaluate(context, box, phases.values);
            var limited = false;
            for (0..box.rows) |row| {
                const first = row * strong;
                for (0..n) |unknown| for (phases.point[unknown * strong ..][0..strong], phases.at(phases.values, unknown)[first..][0..strong], phases.at(phases.currents, unknown)[first..][0..strong]) |*value, here, moved| {
                    value.* = here - moved;
                };
                assembly.seedLimits(context.circuit, context.layout, &phases.stage, phases.point, context.pool);
                for (0..n) |unknown| @memcpy(phases.point[unknown * strong ..][0..strong], phases.at(phases.values, unknown)[first..][0..strong]);
                if (phases.asleep) |*asleep| asleep.linearize(context, &phases.stage, phases.point) else assembly.linearize(.iteration, context.circuit, context.layout, &phases.stage, phases.point, context.pool, context.width, context.site);
                if (phases.bends) |bends| bends.look(context.circuit, context.layout, &phases.stage, box, row);
                assembly.limitedLanes(context.circuit, context.layout, &phases.stage, phases.limited);
                limited = limited or std.mem.findScalar(bool, phases.limited, true) != null;
                T.assemble(system, phases.stage, &phases.planes, phases.point[0 .. n * strong], context.pool, context.width, context.site);
                T.capacitance(system, &phases.stage, &phases.planes, context.pool, context.width);
                T.charges(system, &phases.stage, &phases.planes, phases.point[0 .. n * strong], phases.point_charge, context.pool, context.width);
                for ([_][]f64{ phases.currents, phases.charges, phases.slots[0], phases.slots[1] }, [_][]const f64{ phases.planes.residual, phases.point_charge, phases.planes.jacobian, phases.planes.capacitance }) |into, from| {
                    for (0..into.len / all) |entry| @memcpy(into[entry * all + first ..][0..strong], from[entry * strong ..][0..strong]);
                }
            }
            const projected = probe.begin(context.site.io, context.site.ledger);
            const Shared = struct { phases: *const Self, out: []f64 };
            phases.each(context.pool, &Shared{ .phases = phases, .out = out }, struct {
                fn one(shared: *const Shared, row: usize, whole: []f64) void {
                    const own = shared.phases;
                    var room = whole;
                    const by = take(&room, own.box.all);
                    const both = [2][]f64{ take(&room, own.span), take(&room, own.span) };
                    for (own.rows, own.slots, [2][]f64{ own.currents, own.charges }, both, 0..) |rows, slots, samples, into, part| {
                        rows.times(row, slots, own.slopes, by);
                        if (own.asleep) |*asleep| {
                            asleep.add(part, row, own.slopes, by);
                            asleep.addValues(part, row, own.values, own.at(samples, row));
                        }
                        own.box.project(own.at(samples, row), by, into, room);
                    }
                    own.withRates(both, shared.out[row * own.span ..][0..own.span]);
                }
            }.one);
            probe.end(projected, context.site.io, context.site.ledger, context.site.worker, context.site.query, .assemble, n * all);
            return limited;
        }

        /// `values` and `slopes`, those of the wave `harmonics`.
        pub fn spread(phases: *Self, context: anytype, harmonics: []const f64) void {
            const Shared = struct { phases: *const Self, harmonics: []const f64 };
            phases.each(context.pool, &Shared{ .phases = phases, .harmonics = harmonics }, struct {
                fn one(shared: *const Shared, unknown: usize, room: []f64) void {
                    const own = shared.phases;
                    const from = shared.harmonics[unknown * own.span ..][0..own.span];
                    own.box.waves(.value, from, own.at(own.values, unknown), room);
                    own.box.waves(.slope, from, own.at(own.slopes, unknown), room);
                }
            }.one);
        }

        /// `out = J in`: the projection of the products with the slopes at the phases, and of their derivative along the last axis.
        pub fn apply(phases: *Self, context: anytype, in: []const f64, out: []f64) void {
            phases.pass(context, in, .{ .rates = out });
        }

        /// The two parts of `J in` at each product, the currents' and the charges' before they turn: `J(w) in` is `parts[0] + j (k.w + w) parts[1]`.
        pub fn split(phases: *Self, context: anytype, in: []const f64, parts: [2][]f64) void {
            phases.pass(context, in, .{ .split = parts });
        }

        /// Adds to `out` the transpose of the currents' part (`part` 0) or the charges' (1) of what `split` does, on `in`. Both stand at the products' conjugates: an answer `y` to
        /// the transposed equations has `y_k` at `-k`, where it is a wave of the phases as any other. `columns` are those of `rows`' patterns.
        pub fn transposed(phases: *Self, context: anytype, part: u1, columns: *const Rows, in: []const f64, out: []f64) void {
            const Shared = struct { phases: *const Self, slots: []const f64, columns: *const Rows, in: []const f64, out: []f64 };
            const shared: Shared = .{ .phases = phases, .slots = phases.slots[part], .columns = columns, .in = in, .out = out };
            // The projection turned round: a mean gives each phase its share, by the taper, and the slopes' half the sign of `k`.
            phases.each(context.pool, &shared, struct {
                fn one(of: *const Shared, unknown: usize, whole: []f64) void {
                    const own, const box = .{ of.phases, of.phases.box };
                    const half = box.mixes.len;
                    var room = whole;
                    const turned = take(&room, own.span);
                    const from = of.in[unknown * own.span ..][0..own.span];
                    const last, const count = .{ box.count - 1, @as(f64, @floatFromInt(box.phases[box.count - 1])) };
                    for (0..half) |product| {
                        const taper = box.taperOf(product);
                        turned[product], turned[half + product] = .{ taper * from[product], taper * from[half + product] };
                    }
                    box.waves(.value, turned, own.at(own.slopes, unknown), room);
                    for (0..half) |product| {
                        const sign = @as(f64, @floatFromInt(std.math.sign(box.mixes[product][last]))) / count;
                        turned[product], turned[half + product] = .{ -sign * from[half + product], sign * from[product] };
                    }
                    box.waves(.value, turned, own.at(own.values, unknown), room);
                }
            }.one);
            phases.each(context.pool, &shared, struct {
                fn one(of: *const Shared, column: usize, whole: []f64) void {
                    const own, const box, const list = .{ of.phases, of.phases.box, of.columns };
                    const half = box.mixes.len;
                    var room = whole;
                    const made, const sloped = .{ take(&room, box.all), take(&room, box.all) };
                    const none = take(&room, box.all);
                    const both = [2][]f64{ take(&room, own.span), take(&room, own.span) };
                    @memset(made, 0);
                    @memset(sloped, 0);
                    @memset(none, 0);
                    for (list.slots[list.starts[column]..list.starts[column + 1]], list.columns[list.starts[column]..list.starts[column + 1]]) |slot, row| {
                        own.times(own.at(of.slots, slot), own.at(own.values, row), own.at(own.slopes, row), made, sloped);
                    }
                    for ([2][]const f64{ sloped, made }, both) |samples, into| box.project(samples, none, into, room);
                    const into = of.out[column * own.span ..][0..own.span];
                    for (0..half) |product| {
                        const k: f64 = @floatFromInt(box.mixes[product][box.count - 1]);
                        const by = 1 / box.taperOf(product);
                        into[product] += by * (both[0][product] + k * both[1][half + product]);
                        into[half + product] += by * (both[0][half + product] - k * both[1][product]);
                    }
                }
            }.one);
        }

        /// Calls `one(context, entry, room)` for every unknown, some at a time, `room` the worker's own: an entry reads none that another writes.
        pub fn each(phases: *const Self, pool: *exec.Pool, context: anytype, comptime one: anytype) void {
            const Shared = struct { rooms: []f64, room: usize, n: usize, context: @TypeOf(context) };
            const shared: Shared = .{ .rooms = phases.rooms, .room = phases.room, .n = phases.n, .context = context };
            pool.run(@intCast(@divCeil(phases.n, stretch)), &shared, struct {
                fn chunk(of: *const Shared, index: u32, worker: u32) void {
                    const first = index * @as(usize, stretch);
                    for (first..@min(of.n, first + stretch)) |entry| one(of.context, entry, of.rooms[worker * of.room ..][0..of.room]);
                }
            }.chunk);
        }

        // ---- private ----

        /// `J in` as `into` wants it: its parts, or both as one at the products' own frequencies.
        fn pass(phases: *Self, context: anytype, in: []const f64, into: union(enum) { rates: []f64, split: [2][]f64 }) void {
            phases.spread(context, in);
            const Shared = struct { phases: *const Self, into: @TypeOf(into) };
            phases.each(context.pool, &Shared{ .phases = phases, .into = into }, struct {
                fn one(shared: *const Shared, row: usize, whole: []f64) void {
                    const own = shared.phases;
                    var room = whole;
                    const made, const sloped = .{ take(&room, own.box.all), take(&room, own.box.all) };
                    var both = [2][]f64{ take(&room, own.span), take(&room, own.span) };
                    if (shared.into == .split) for (&both, shared.into.split) |*part, plane| {
                        part.* = plane[row * own.span ..][0..own.span];
                    };
                    for (own.rows, own.slots, both, 0..) |rows, slots, out, part| {
                        @memset(made, 0);
                        @memset(sloped, 0);
                        for (rows.slots[rows.starts[row]..rows.starts[row + 1]], rows.columns[rows.starts[row]..rows.starts[row + 1]]) |slot, column| {
                            own.times(own.at(slots, slot), own.at(own.values, column), own.at(own.slopes, column), made, sloped);
                        }
                        if (own.asleep) |*asleep| {
                            asleep.add(part, row, own.values, made);
                            asleep.add(part, row, own.slopes, sloped);
                        }
                        own.box.project(made, sloped, out, room);
                    }
                    if (shared.into == .rates) own.withRates(both, shared.into.rates[row * own.span ..][0..own.span]);
                }
            }.one);
        }

        /// Adds `g a` to `made`, and its derivative along the last axis, `g b + g' a`, to `sloped`: `b` that of `a`, and `g'` by the values of `g` at all phases of that axis.
        fn times(phases: *const Self, g: []const f64, a: []const f64, b: []const f64, made: []f64, sloped: []f64) void {
            const count: usize = phases.box.phases[phases.box.count - 1];
            const inner = g.len / count;
            var first: usize = 0;
            inline for (.{ 8, 1 }) |width| {
                const F = core.lanes.Lanes(f64, width);
                while (first + width <= inner) : (first += width) for (0..count) |to| {
                    var slope = F.splat(0);
                    for (phases.box.derivative[to * count ..][0..count], 0..) |by, from| slope += F.splat(by) * F.load(g, from * inner + first);
                    const place = to * inner + first;
                    const value, const wave = .{ F.load(g, place), F.load(a, place) };
                    F.store(made, place, F.load(made, place) + value * wave);
                    F.store(sloped, place, F.load(sloped, place) + value * F.load(b, place) + slope * wave);
                };
            }
        }

        /// `out`, currents and the rates of charges: `I_k + j (k.w) Q_k`.
        fn withRates(phases: *const Self, both: [2][]const f64, out: []f64) void {
            const half = phases.box.mixes.len;
            for (phases.box.omega, 0..) |omega, product| {
                out[product] = both[0][product] - omega * both[1][half + product];
                out[half + product] = both[0][half + product] + omega * both[1][product];
            }
        }
    };
}
