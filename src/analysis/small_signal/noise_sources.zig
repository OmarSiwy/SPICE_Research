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
/// One row per source, device generators card by card (`Circuit.parts`), generator by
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
    /// Per part of the circuit, and one past the last, the devices and the sources before it.
    begins: []Begin = &.{},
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
        const begins = try gpa.alloc(Begin, circuit.parts.len + 1);
        errdefer gpa.free(begins);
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
            .begins = begins,
            .ground = circuit.unknown_count,
        };
        var next: u32 = 0;
        begins[0] = .{ .devices = 0, .sources = 0 };
        for (circuit.parts, begins[0..circuit.parts.len], begins[1..]) |part, begin, *past| {
            const offsets = layout.offsets[part.batch];
            const record = device.layoutOf(device.kindOf(circuit.batches[part.batch]));
            // By the first row of a source, where its latest one begins.
            var latest: [std.math.maxInt(u8)]u32 = undefined;
            for (record.generators[0..record.generator_count], 0..) |generator, position| {
                if (!carried.holds(generator.kind)) continue;
                if (generator.first != position) for (0..part.count) |instance| {
                    sources.next[latest[generator.first] + instance] = @intCast(next + instance);
                    sources.follows[next + instance] = true;
                };
                latest[generator.first] = next;
                for (part.first..part.first + part.count) |instance| {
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
            past.* = .{ .devices = begin.devices + part.count, .sources = next };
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
        gpa.free(sources.begins);
        sources.* = undefined;
    }

    /// Writes every source's density at each operating point: `x` holds
    /// the points, `x[unknown * point_count + point]`, then ground at zero
    /// (`Linearized.x`), `stage` what the devices remember there, a lane a point, and are told at all of them
    /// (`Linearized.stage`). Each device generator is the model's `noise` at
    /// its instance's unknowns, evaluated one point at a time (a production
    /// model's through its library); a linear resistor's is `4 k T G`. The devices
    /// are shared out over `pool`; the bytes do not depend on it. Allocates nothing.
    /// Asserts the sizes of both.
    pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64, stage: *const assembly.Stage, pool: *exec.Pool) void {
        const points = sources.point_count;
        assert(x.len == @as(usize, layout.entry_count) * points and stage.lane_count == points);
        assert(sources.begins.len == circuit.parts.len + 1);
        const devices = sources.begins[circuit.parts.len];
        pool.run(@divCeil(devices.devices, Pass.stretch), &Pass{ .sources = sources, .circuit = circuit, .layout = layout, .x = x, .stage = stage }, Pass.share);
        var next: usize = devices.sources;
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

/// How many devices and how many of their sources lie before a part of the circuit.
const Begin = struct { devices: u32, sources: u32 };

/// The densities of all devices, one behind the other as `Circuit.parts` has them, a stretch of them a share.
const Pass = struct {
    sources: *Sources,
    circuit: *const Circuit,
    layout: assembly.Layout,
    x: []const f64,
    stage: *const assembly.Stage,

    /// Devices a share: some 10 us of a compact model at one point.
    const stretch = 16;

    fn share(pass: *const Pass, index: u32, _: u32) void {
        const begins = pass.sources.begins;
        const end = @min((index + 1) * stretch, begins[begins.len - 1].devices);
        var at = index * stretch;
        // The last part that begins at or before the first device of the share; one without devices has none after it.
        var part = std.sort.partitionPoint(Begin, begins, at, struct {
            fn before(first: u32, begin: Begin) bool {
                return begin.devices <= first;
            }
        }.before) - 1;
        var room: [core.circuit.held_words_max]f64 = undefined;
        while (at < end) : (part += 1) {
            const own = pass.circuit.parts[part];
            const batch = pass.circuit.batches[own.batch];
            const of: Of = .{ .pass = pass, .part = own, .card = own.words(&room), .kind = device.kindOf(batch), .batch = batch, .offsets = pass.layout.offsets[own.batch], .first = begins[part].sources };
            const past = @min(end, begins[part + 1].devices);
            for (at - begins[part].devices + own.first..past - begins[part].devices + own.first) |instance| {
                if (device.handWrittenOf(of.kind)) |hand| switch (hand) {
                    inline else => |model| of.handWritten(model, instance),
                } else of.library(instance);
            }
            at = past;
        }
    }
};

/// The devices of one part, whose sources begin at `first`.
const Of = struct {
    pass: *const Pass,
    part: core.circuit.Part,
    card: []const f64,
    kind: device.Kind,
    batch: core.circuit.Batch,
    offsets: assembly.Offsets,
    first: usize,

    /// Writes the unknowns of `instance` at `point` into `at`.
    fn gather(of: *const Of, instance: usize, point: usize, at: []f64) void {
        for (at, 0..) |*value, unknown| {
            value.* = of.pass.x[laneIndex(of.pass.layout.entries[of.offsets.first_unknown + unknown * of.offsets.instance_count + instance], point, of.pass.sources.point_count)];
        }
    }

    /// An instance of hand-written model `kind`.
    fn handWritten(of: *const Of, comptime kind: device.HandWritten, instance: usize) void {
        const D = device.Device(kind);
        if (comptime contract.generatorCount(D) == 0) return;
        const model = device.modelOf(kind, of.batch);
        for (0..of.pass.sources.point_count) |point| {
            var at: [contract.unknownCount(D)]f64 = undefined;
            of.gather(instance, point, &at);
            var fields: contract.Lanes(D.Instance, f64) = undefined;
            inline for (@typeInfo(D.Instance).@"struct".field_names, 0..) |field_name, field| {
                @field(fields, field_name) = of.batch.field(field)[instance];
            }
            of.keep(instance, point, &contract.noise(D, Lanes(f64, 1), at, model, fields), &contract.noiseExponents(D, Lanes(f64, 1), model, fields));
        }
    }

    /// An instance of a production model through its library, one call a point.
    fn library(of: *const Of, instance: usize) void {
        const record = device.layoutOf(of.kind);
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
        // Held here, for a write through `value` may be to any of them as far as the compiler knows.
        const points, const fields, const remembered, const offsets = .{ of.pass.sources.point_count, of.pass.stage.fields, of.pass.stage.state.committed, of.offsets };
        // Alike at every point: what it was built with, and what the analysis tells it.
        for (values[n..][0..record.field_count], 0..) |*value, field| value.* = fields[laneIndex(offsets.first_field + field * offsets.instance_count + instance, 0, points)];
        for (0..points) |point| {
            for (values[n + record.field_count ..][0..record.state_count], 0..) |*value, state| {
                value.* = remembered[laneIndex(offsets.first_state + state * offsets.instance_count + instance, point, points)];
            }
            of.gather(instance, point, values[0..n]);
            _ = device.entriesOf(of.kind).noise(&.{ .inputs = &in, .outputs = &out, .card = of.card.ptr, .first = 0, .end = 1 });
            of.keep(instance, point, densities[0..generators], densities[generators..][0..generators]);
        }
    }

    /// Files one instance's densities and exponents at one point, those carried.
    fn keep(of: *const Of, instance: usize, point: usize, densities: []const f64, exponents: []const f64) void {
        const sources = of.pass.sources;
        const record = device.layoutOf(of.kind);
        var held: usize = 0;
        for (record.generators[0..record.generator_count], densities, exponents) |generator, density, exponent| {
            if (!sources.carried.holds(generator.kind)) continue;
            const at = laneIndex(of.first + held * of.part.count + (instance - of.part.first), point, sources.point_count);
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
    for (circuit.parts) |part| {
        const kind = device.kindOf(circuit.batches[part.batch]);
        const record = device.layoutOf(kind);
        for (record.generators[0..record.generator_count]) |generator| if (carried.holds(generator.kind)) for (part.first..part.first + part.count) |instance| {
            into[next] = try std.fmt.allocPrint(arena, prefix ++ "{s}.{d}.{d}.{s}", .{ device.nameOf(kind), part.batch, instance, std.mem.span(generator.name) });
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
