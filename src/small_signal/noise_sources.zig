//! The circuit's noise sources: a circuit, its device layout and a lane
//! batch of operating points in; one row per source out, the unknown its
//! current enters and the one it leaves (ground as the plane's last entry),
//! its one-sided density at each operating point, and where it comes from.
//! Device sources are the contract's declarations (`noise_generators`, and
//! `noise` evaluated at the point): the five models declare thermal noise
//! (RT, LRS's series resistance), shot noise (EM1's two junctions) and the
//! channel's thermal noise (SQL); a production model the generators its
//! library maps (thermal, shot and flicker, docs/DECISIONS.md M10 and NO2),
//! through the library's `noise` entry. A flicker source's density is the one
//! at 1 Hz, with its exponent beside it; the caller says whether it carries
//! them (`device.Carried`). A source that stands in several rows of a model
//! (PSP's induced gate noise, whose other end is in the channel) is one: its
//! first row has the share of all, the others none (`power`). Linear resistors add
//! their thermal noise, `4 k T G`, at `Circuit.kelvin`. A density is in
//! the square of its row's unit per hertz: A^2/Hz on a node row, V^2/Hz on a
//! branch row (LRS's series voltage).
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (the noise
//! column) and `analyses/05-noise-and-sensitivity-adjoint.md` section 2
//! (the sources of the shared circuit, a source between two rows);
//! docs/DEVICE_INTERFACE.md section 2 (`noise_generators`, `noise`).
//!
//! Contents:
//! - `pub const Sources = struct`: every source of a circuit.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32, carried: device.Carried) Allocator.Error!Sources`
//!     - `pub fn deinit(sources: *Sources, gpa: Allocator) void`
//!     - `pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64, remembered: []const f64, pool: *exec.Pool) void`
//!     - `pub fn silence(sources: *Sources, circuit: *const Circuit, point: usize, resistors: []const u32) void`
//!     - `pub fn response(sources: *const Sources, source: usize, point: usize, gains: anytype) Response`: its rows' amplitudes at an output, summed.
//!     - `pub fn power(sources: *const Sources, source: usize, point: usize, gains: anytype) f64`: the square of that.
//!     - `pub fn powers(sources: *const Sources, comptime F: type, source: usize, point: usize, gains: Gains) F.V`: at adjacent frequencies.
//! - `pub const Response = struct`: a source's gain at an output, and its density.
//! - `pub const Gains = struct`: the gains off an adjoint over frequencies.
//!     - `pub fn of(gains: Gains, into: u32, from: u32) [2]f64`
//! - `pub fn count(circuit: *const Circuit, carried: device.Carried) u32`: how many sources a circuit has.
//! - `pub fn names(arena: Allocator, circuit: *const Circuit, carried: device.Carried, comptime prefix: []const u8, into: [][]const u8) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const Lanes = core.lanes.Lanes;

/// Every noise source of a circuit at a lane batch of operating points.
/// One row per source, device generators batch by batch, generator by
/// generator, instance by instance, then the linear resistors.
pub const Sources = struct {
    count: u32,
    point_count: u32,
    /// The unknown each source's current enters, `ground` for ground.
    row: []u32,
    /// The unknown it leaves through, `ground` for ground.
    return_row: []u32,
    /// `density[source * point_count + point]`, one-sided; a flicker source's at 1 Hz.
    density: []f64,
    /// As `density`: a flicker source's falls as the frequency to this; zero for a white one.
    exponent: []f64,
    /// Whether each source is a flicker one.
    flickers: []bool,
    /// Whether a row is a further one of a source before it, which has its share.
    follows: []bool,
    /// The next row of the same source, `last` for none.
    next: []u32,
    carried: device.Carried,
    /// The row index that stands for ground: the unknown count.
    ground: u32,

    /// No further row.
    pub const last = std.math.maxInt(u32);

    /// Lays out the sources of `circuit` that are `carried` for `point_count` operating
    /// points; densities come with `evaluate`. Caller owns the result and
    /// must `deinit` it with `gpa`.
    /// Asserts that `point_count >= 1`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32, carried: device.Carried) Allocator.Error!Sources {
        assert(point_count >= 1);
        const total = count(circuit, carried);
        const rows = try gpa.alloc(u32, 3 * @as(usize, total));
        errdefer gpa.free(rows);
        const flags = try gpa.alloc(bool, 2 * @as(usize, total));
        errdefer gpa.free(flags);
        const planes = try gpa.alloc(f64, 2 * @as(usize, total) * point_count);
        @memset(flags, false);
        @memset(rows[2 * @as(usize, total) ..], last);
        @memset(planes, 0);
        var sources: Sources = .{
            .count = total,
            .point_count = point_count,
            .row = rows[0..total],
            .return_row = rows[total..][0..total],
            .next = rows[2 * @as(usize, total) ..],
            .density = planes[0 .. planes.len / 2],
            .exponent = planes[planes.len / 2 ..],
            .flickers = flags[0..total],
            .follows = flags[total..],
            .carried = carried,
            .ground = circuit.unknown_count,
        };
        var next: u32 = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| {
            const record = device.layoutOf(device.kindOf(batch));
            // By the first row of a source, where its latest one begins.
            var latest: [std.math.maxInt(u8)]u32 = undefined;
            for (record.generators[0..record.generator_count], 0..) |generator, position| {
                if (!carried.holds(generator.kind)) continue;
                if (generator.first != position) for (0..batch.instance_count) |instance| {
                    sources.next[latest[generator.first] + instance] = @intCast(next + instance);
                    sources.follows[next + instance] = true;
                };
                latest[generator.first] = next;
                for (0..batch.instance_count) |instance| {
                    const entry = offsets.first_unknown + @as(usize, generator.row) * offsets.instance_count + instance;
                    sources.row[next] = layout.entries[entry];
                    sources.flickers[next] = generator.kind == .flicker;
                    sources.return_row[next] = if (generator.return_row == device.abi.no_row)
                        sources.ground
                    else
                        layout.entries[offsets.first_unknown + @as(usize, generator.return_row) * offsets.instance_count + instance];
                    next += 1;
                }
            }
        }
        const resistors = circuit.resistors;
        for (resistors.a, resistors.b) |a, b| {
            sources.row[next] = rowOf(a, sources.ground);
            sources.return_row[next] = rowOf(b, sources.ground);
            next += 1;
        }
        assert(next == total);
        return sources;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(sources: *Sources, gpa: Allocator) void {
        gpa.free(sources.row.ptr[0 .. 3 * @as(usize, sources.count)]);
        gpa.free(sources.density.ptr[0 .. 2 * sources.density.len]);
        gpa.free(sources.flickers.ptr[0 .. 2 * @as(usize, sources.count)]);
        sources.* = undefined;
    }

    /// Writes every source's density at each operating point: `x` holds
    /// the points, `x[unknown * point_count + point]`, then ground at zero
    /// (`Linearized.x`), `remembered` what the devices remember there (the committed
    /// state of `Linearized.stage`). Each device generator is the model's `noise` at
    /// its instance's unknowns, evaluated one point at a time (a production
    /// model's through its library); a linear resistor's is `4 k T G`. A batch's instances
    /// are shared out over `pool`; the bytes do not depend on it. Allocates nothing.
    /// Asserts the sizes of both.
    pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64, remembered: []const f64, pool: *exec.Pool) void {
        const points = sources.point_count;
        assert(x.len == @as(usize, layout.entry_count) * points and remembered.len == @as(usize, layout.state_count) * points);
        var next: usize = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| {
            const kind = device.kindOf(batch);
            const here = @as(usize, carriedOf(device.layoutOf(kind), sources.carried)) * batch.instance_count;
            if (here == 0) continue;
            const pass: Pass = .{ .sources = sources, .kind = kind, .batch = batch, .offsets = offsets, .layout = layout, .x = x, .remembered = remembered, .first = next };
            pool.run(@divCeil(batch.instance_count, Pass.stretch), &pass, Pass.part);
            next += here;
        }
        const boltzmann = device.physics.boltzmann;
        for (circuit.resistors.siemens) |siemens| {
            for (0..points) |point| sources.density[laneIndex(next, point, points)] = 4 * boltzmann * circuit.kelvin * siemens;
            next += 1;
        }
        assert(next == sources.count);
    }

    /// Takes the noise of the circuit's `resistors`, by row, away at `point`: their sources stay, at a density of zero.
    /// A row may be named twice. Asserts resistors of the circuit.
    pub fn silence(sources: *Sources, circuit: *const Circuit, point: usize, resistors: []const u32) void {
        assert(point < sources.point_count);
        const first = sources.count - circuit.resistors.a.len;
        for (resistors) |resistor| {
            assert(resistor < circuit.resistors.a.len);
            sources.density[laneIndex(first + resistor, point, sources.point_count)] = 0;
        }
    }

    /// The response to `source` at `point` and the density it has: `gains.of(into, from)` is the complex response
    /// to a unit that enters one row and leaves the other. Of a source with several rows the amplitudes are
    /// summed, for it is one noise times the rows' factors, and the density is 1. A flicker one's is at 1 Hz.
    /// Asserts a source's first row.
    pub fn response(sources: *const Sources, source: usize, point: usize, gains: anytype) Response {
        assert(!sources.follows[source]);
        const alone = gains.of(sources.row[source], sources.return_row[source]);
        if (sources.next[source] == last) return .{ .gain = alone, .density = sources.density[laneIndex(source, point, sources.point_count)] };
        var sum = [2]f64{ 0, 0 };
        var row: u32 = @intCast(source);
        for (0..sources.count) |_| {
            const part = gains.of(sources.row[row], sources.return_row[row]);
            const density = sources.density[laneIndex(row, point, sources.point_count)];
            const factor = std.math.copysign(@sqrt(@abs(density)), density);
            for (&sum, part) |*into, value| into.* += factor * value;
            row = sources.next[row];
            if (row == last) return .{ .gain = sum, .density = 1 };
        }
        unreachable; // a row is linked once
    }

    /// What `source` adds to an output at `point`: the square of its `response`.
    pub fn power(sources: *const Sources, source: usize, point: usize, gains: anytype) f64 {
        const answer = sources.response(source, point, gains);
        const re, const im = answer.gain;
        return (re * re + im * im) * answer.density;
    }

    /// `power` at `gains`'s frequency and those after it, `F.width` of them, with the bits each has alone.
    pub fn powers(sources: *const Sources, comptime F: type, source: usize, point: usize, gains: Gains) F.V {
        if (F.width == 1 or sources.next[source] != last) {
            var each: [F.width]f64 = undefined;
            for (&each, gains.frequency..) |*value, frequency| value.* = sources.power(source, point, Gains{ .adjoint = gains.adjoint, .frequency = frequency, .frequencies = gains.frequencies });
            return F.load(&each, 0);
        }
        const enters = laneIndex(sources.row[source], gains.frequency, gains.frequencies);
        const leaves = laneIndex(sources.return_row[source], gains.frequency, gains.frequencies);
        const re = F.load(gains.adjoint[0], enters) - F.load(gains.adjoint[0], leaves);
        const im = F.load(gains.adjoint[1], enters) - F.load(gains.adjoint[1], leaves);
        return (re * re + im * im) * F.splat(sources.density[laneIndex(source, point, sources.point_count)]);
    }
};

/// A source's response at an output, and the density that its square is to be multiplied by.
pub const Response = struct { gain: [2]f64, density: f64 };

/// The gains of `Sources.response` off an adjoint plane of `frequencies`, its row past the last unknown zero for ground.
pub const Gains = struct {
    adjoint: [2][]const f64,
    frequency: usize,
    frequencies: usize,

    /// The output's response to a unit that enters `into` and leaves `from`.
    pub fn of(gains: Gains, into: u32, from: u32) [2]f64 {
        const enters = laneIndex(into, gains.frequency, gains.frequencies);
        const leaves = laneIndex(from, gains.frequency, gains.frequencies);
        return .{ gains.adjoint[0][enters] - gains.adjoint[0][leaves], gains.adjoint[1][enters] - gains.adjoint[1][leaves] };
    }
};

/// One batch's densities, its first source at `first`, a stretch of its instances a part.
const Pass = struct {
    sources: *Sources,
    kind: device.Kind,
    batch: core.circuit.Batch,
    offsets: assembly.Offsets,
    layout: assembly.Layout,
    x: []const f64,
    remembered: []const f64,
    first: usize,

    /// Instances a part: some 10 us of a compact model at one point.
    const stretch = 16;

    fn part(pass: *const Pass, index: u32, worker: u32) void {
        _ = worker;
        const end = @min((index + 1) * stretch, pass.batch.instance_count);
        for (index * stretch..end) |instance| {
            if (device.handWrittenOf(pass.kind)) |hand| switch (hand) {
                inline else => |model| pass.handWritten(model, instance),
            } else pass.library(instance);
        }
    }

    /// Writes the unknowns of `instance` at `point` into `at`.
    fn gather(pass: *const Pass, instance: usize, point: usize, at: []f64) void {
        for (at, 0..) |*value, unknown| {
            value.* = pass.x[laneIndex(pass.layout.entries[pass.offsets.first_unknown + unknown * pass.offsets.instance_count + instance], point, pass.sources.point_count)];
        }
    }

    /// An instance of hand-written model `kind`.
    fn handWritten(pass: *const Pass, comptime kind: device.HandWritten, instance: usize) void {
        const D = device.Device(kind);
        if (comptime contract.generatorCount(D) == 0) return;
        const model = device.modelOf(kind, pass.batch);
        for (0..pass.sources.point_count) |point| {
            var at: [contract.unknownCount(D)]f64 = undefined;
            pass.gather(instance, point, &at);
            var fields: contract.Lanes(D.Instance, f64) = undefined;
            inline for (@typeInfo(D.Instance).@"struct".field_names, 0..) |field_name, field| {
                @field(fields, field_name) = pass.batch.field(field)[instance];
            }
            pass.keep(instance, point, &contract.noise(D, Lanes(f64, 1), at, model, fields), &contract.noiseExponents(D, Lanes(f64, 1), model, fields));
        }
    }

    /// An instance of a production model through its library, one call a point.
    fn library(pass: *const Pass, instance: usize) void {
        const record = device.layoutOf(pass.kind);
        const n: usize = record.unknown_count;
        const generators: usize = record.generator_count;
        const inputs = n + record.field_count + record.state_count;
        assert(inputs <= columns_max);
        assert(2 * generators <= columns_max);
        var values: [columns_max]f64 = undefined;
        var densities: [columns_max]f64 = undefined;
        var in: [columns_max][*]const f64 = undefined;
        var out: [columns_max][*]f64 = undefined;
        for (0..inputs) |column| in[column] = values[column..].ptr;
        for (0..2 * generators) |column| out[column] = densities[column..].ptr;
        for (values[n..][0..record.field_count], 0..) |*value, field| value.* = pass.batch.field(@intCast(field))[instance];
        for (0..pass.sources.point_count) |point| {
            for (values[n + record.field_count ..][0..record.state_count], 0..) |*value, state| {
                value.* = pass.remembered[laneIndex(pass.offsets.first_state + state * pass.offsets.instance_count + instance, point, pass.sources.point_count)];
            }
            pass.gather(instance, point, values[0..n]);
            device.entriesOf(pass.kind).noise(&.{ .inputs = &in, .outputs = &out, .card = pass.batch.card.ptr, .first = 0, .end = 1 });
            pass.keep(instance, point, densities[0..generators], densities[generators..][0..generators]);
        }
    }

    /// Files one instance's densities and exponents at one point, those carried.
    fn keep(pass: *const Pass, instance: usize, point: usize, densities: []const f64, exponents: []const f64) void {
        const sources = pass.sources;
        const record = device.layoutOf(pass.kind);
        var held: usize = 0;
        for (record.generators[0..record.generator_count], densities, exponents) |generator, density, exponent| {
            if (!sources.carried.holds(generator.kind)) continue;
            const at = laneIndex(pass.first + held * pass.batch.instance_count + instance, point, sources.point_count);
            sources.density[at] = density;
            sources.exponent[at] = exponent;
            held += 1;
        }
    }
};

/// The most input columns, and twice the most generators, of one production
/// model's library call here.
const columns_max = 1024;

/// How many noise sources `circuit` has: every `carried` generator of every
/// device instance, then one per linear resistor.
pub fn count(circuit: *const Circuit, carried: device.Carried) u32 {
    var total: u32 = @intCast(circuit.resistors.siemens.len);
    for (circuit.batches) |batch| total += carriedOf(device.layoutOf(device.kindOf(batch)), carried) * batch.instance_count;
    return total;
}

/// Writes into `into` the name of every source behind `prefix`, in the order `Sources` lays them out:
/// `<model>.<batch>.<instance>.<generator>` for a device's,
/// `r<index>.thermal` for a linear resistor's. Allocates them from `arena`.
/// Asserts one entry per source.
pub fn names(arena: Allocator, circuit: *const Circuit, carried: device.Carried, comptime prefix: []const u8, into: [][]const u8) Allocator.Error!void {
    assert(into.len == count(circuit, carried));
    var next: usize = 0;
    for (circuit.batches, 0..) |batch, batch_index| {
        const kind = device.kindOf(batch);
        const record = device.layoutOf(kind);
        for (record.generators[0..record.generator_count]) |generator| if (carried.holds(generator.kind)) for (0..batch.instance_count) |instance| {
            into[next] = try std.fmt.allocPrint(arena, prefix ++ "{s}.{d}.{d}.{s}", .{ @tagName(kind), batch_index, instance, std.mem.span(generator.name) });
            next += 1;
        };
    }
    for (into[next..], 0..) |*one, resistor| one.* = try std.fmt.allocPrint(arena, prefix ++ "r{d}.thermal", .{resistor});
}

// ---- private ----

/// How many of `record`'s generators are `carried`.
fn carriedOf(record: *const device.abi.Layout, carried: device.Carried) u32 {
    var held: u32 = 0;
    for (record.generators[0..record.generator_count]) |generator| held += @intFromBool(carried.holds(generator.kind));
    return held;
}

/// The unknown of node `node`, or `ground`.
fn rowOf(node: core.circuit.NodeId, ground: u32) u32 {
    return if (node == core.circuit.ground) ground else node.index();
}
