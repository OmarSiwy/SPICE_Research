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
//! them (`device.Carried`). Linear resistors add
//! their thermal noise, `4 k T G`, at `temperature_kelvin`. A density is in
//! the square of its row's unit per hertz: A^2/Hz on a node row, V^2/Hz on a
//! branch row (LRS's series voltage).
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (the noise
//! column) and `analyses/05-noise-and-sensitivity-adjoint.md` section 2
//! (the sources of the shared circuit, a source between two rows);
//! docs/DEVICE_INTERFACE.md section 2 (`noise_generators`, `noise`).
//!
//! Contents:
//! - `pub const temperature_kelvin`: the temperature of the linear resistors' noise.
//! - `pub const Sources = struct`: every source of a circuit.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32, carried: device.Carried) Allocator.Error!Sources`
//!     - `pub fn deinit(sources: *Sources, gpa: Allocator) void`
//!     - `pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64, pool: *exec.Pool) void`
//!     - `pub fn silence(sources: *Sources, circuit: *const Circuit, point: usize, resistors: []const u32) void`
//! - `pub fn count(circuit: *const Circuit, carried: device.Carried) u32`: how many sources a circuit has.
//! - `pub fn name(arena: Allocator, circuit: *const Circuit, source: u32, carried: device.Carried) Allocator.Error![]const u8`: a source's name.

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

/// The temperature of a linear resistor's thermal noise, 27 degrees, which is
/// SPICE's and every production model's; the circuit carries none of its own.
pub const temperature_kelvin = 300.15;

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
    carried: device.Carried,
    /// The row index that stands for ground: the unknown count.
    ground: u32,

    /// Lays out the sources of `circuit` that are `carried` for `point_count` operating
    /// points; densities come with `evaluate`. Caller owns the result and
    /// must `deinit` it with `gpa`.
    /// Asserts that `point_count >= 1`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32, carried: device.Carried) Allocator.Error!Sources {
        assert(point_count >= 1);
        const total = count(circuit, carried);
        const rows = try gpa.alloc(u32, 2 * @as(usize, total));
        errdefer gpa.free(rows);
        const flickers = try gpa.alloc(bool, total);
        errdefer gpa.free(flickers);
        const planes = try gpa.alloc(f64, 2 * @as(usize, total) * point_count);
        @memset(flickers, false);
        @memset(planes, 0);
        var sources: Sources = .{
            .count = total,
            .point_count = point_count,
            .row = rows[0..total],
            .return_row = rows[total..],
            .density = planes[0 .. planes.len / 2],
            .exponent = planes[planes.len / 2 ..],
            .flickers = flickers,
            .carried = carried,
            .ground = circuit.unknown_count,
        };
        var next: u32 = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| {
            const record = device.layoutOf(device.kindOf(batch));
            for (record.generators[0..record.generator_count]) |generator| {
                if (!carried.holds(generator.kind)) continue;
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
        gpa.free(sources.row.ptr[0 .. 2 * @as(usize, sources.count)]);
        gpa.free(sources.density.ptr[0 .. 2 * sources.density.len]);
        gpa.free(sources.flickers);
        sources.* = undefined;
    }

    /// Writes every source's density at each operating point: `x` holds
    /// the points, `x[unknown * point_count + point]`, then ground at zero
    /// (`Linearized.x`). Each device generator is the model's `noise` at
    /// its instance's unknowns, evaluated one point at a time (a production
    /// model's through its library, at its default state, as the operating
    /// point commits none); a linear resistor's is `4 k T G`. A batch's instances
    /// are shared out over `pool`; the bytes do not depend on it. Allocates nothing.
    /// Asserts the size of `x`.
    pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64, pool: *exec.Pool) void {
        const points = sources.point_count;
        assert(x.len == @as(usize, layout.entry_count) * points);
        var next: usize = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| {
            const kind = device.kindOf(batch);
            const here = @as(usize, carriedOf(device.layoutOf(kind), sources.carried)) * batch.instance_count;
            if (here == 0) continue;
            const pass: Pass = .{ .sources = sources, .kind = kind, .batch = batch, .offsets = offsets, .layout = layout, .x = x, .first = next };
            pool.run(@divCeil(batch.instance_count, Pass.stretch), &pass, Pass.part);
            next += here;
        }
        const boltzmann = device.physics.boltzmann;
        for (circuit.resistors.siemens) |siemens| {
            for (0..points) |point| sources.density[laneIndex(next, point, points)] = 4 * boltzmann * temperature_kelvin * siemens;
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
};

/// One batch's densities, its first source at `first`, a stretch of its instances a part.
const Pass = struct {
    sources: *Sources,
    kind: device.Kind,
    batch: core.circuit.Batch,
    offsets: assembly.Offsets,
    layout: assembly.Layout,
    x: []const f64,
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
        @memcpy(values[n + record.field_count ..][0..record.state_count], record.state_defaults[0..record.state_count]);
        for (0..pass.sources.point_count) |point| {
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

/// The name of source `source`, in the order `Sources` lays them out:
/// `<model>.<batch>.<instance>.<generator>` for a device's,
/// `r<index>.thermal` for a linear resistor's. Allocates it from `arena`.
/// Asserts that the source exists.
pub fn name(arena: Allocator, circuit: *const Circuit, source: u32, carried: device.Carried) Allocator.Error![]const u8 {
    assert(source < count(circuit, carried));
    var first: u32 = 0;
    for (circuit.batches, 0..) |batch, batch_index| {
        const kind = device.kindOf(batch);
        const record = device.layoutOf(kind);
        const here = carriedOf(record, carried) * batch.instance_count;
        if (source < first + here) {
            const offset = source - first;
            var before = offset / batch.instance_count;
            const generator = for (record.generators[0..record.generator_count]) |one| {
                if (!carried.holds(one.kind)) continue;
                if (before == 0) break one;
                before -= 1;
            } else unreachable;
            return std.fmt.allocPrint(arena, "{s}.{d}.{d}.{s}", .{ @tagName(kind), batch_index, offset % batch.instance_count, std.mem.span(generator.name) });
        }
        first += here;
    }
    return std.fmt.allocPrint(arena, "r{d}.thermal", .{source - first});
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
