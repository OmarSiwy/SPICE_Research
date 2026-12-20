//! Known-gap checks of the time loop: S4 (item 8). The check is the test
//! that will hold once its body lands, against a closed form; while the
//! body is a stub the check fails with its error. A6's (item 3) passed and
//! sits beside its body, `src/solver/integrate/adjoint_noise.zig`.
//! Cites: build brief 2.5 items 3 and 8, 4.6, 4.7 and 4.10.
//!
//! Contents:
//! - `pub fn warpedEnvelope(gpa: Allocator) anyerror!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const integrate = solver.integrate;
const ground = core.circuit.ground;

/// Oracle: a lossy LC tank (L = 1 uH with 0.1 ohm in series, C = 1 nF)
/// started at 1 V rings at `wd = sqrt(1 / LC - a^2)` with its amplitude
/// falling as `exp(-a t)`, `a = r / 2L`, in closed form. At every slow
/// point the envelope's frequency must be `wd` to 1e-3 and the amplitude
/// of the fundamental of the tank voltage `exp(-a t)` to 1e-2.
pub fn warpedEnvelope(gpa: Allocator) anyerror!void {
    const inductance: f64 = 1e-6;
    const series: f64 = 0.1;
    const capacitance: f64 = 1e-9;
    var circuit = try tankCircuit(gpa, inductance, series, capacitance);
    defer circuit.deinit();
    const node = core.circuit.Circuit.unknownOf(.from(0)).index();
    const harmonics = 3;
    const width = 2 * harmonics + 1;
    const points_max = 64;
    const slow_times = try gpa.alloc(f64, points_max);
    defer gpa.free(slow_times);
    const frequencies = try gpa.alloc(f64, points_max);
    defer gpa.free(frequencies);
    const coefficients = try gpa.alloc(f64, points_max * circuit.unknown_count * width);
    defer gpa.free(coefficients);
    var envelope: integrate.warped_envelope.Envelope = .{ .slow_times = slow_times, .frequencies = frequencies, .harmonics = coefficients };
    const start = try gpa.alloc(f64, circuit.unknown_count);
    defer gpa.free(start);
    @memset(start, 0);
    start[node] = 1;
    const decay = series / (2 * inductance);
    const ringing = @sqrt(1 / (inductance * capacitance) - decay * decay);
    try integrate.warped_envelope.run(gpa, &circuit, start, .{
        .harmonics = harmonics,
        .slow_step = 1e-6,
        .slow_end = 20e-6,
        .phase_entry = .from(node),
        .frequency_guess = 3e7,
    }, &envelope);
    if (envelope.point_count < 2) return error.NoEnvelope;
    for (0..envelope.point_count) |point| {
        if (@abs(frequencies[point] - ringing) > 1e-3 * ringing) return error.FrequencyMoved;
        const fundamental = coefficients[(point * circuit.unknown_count + node) * width ..][1..3];
        const amplitude = std.math.hypot(fundamental[0], fundamental[1]);
        const expected = @exp(-decay * slow_times[point]);
        if (@abs(amplitude - expected) > 1e-2 * expected) return error.AmplitudeMoved;
    }
}

// ---- private ----

/// A capacitor from `top` to ground in parallel with an LRS coil.
fn tankCircuit(gpa: Allocator, inductance: f64, series: f64, capacitance: f64) !core.circuit.Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 4, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const top = b.node("top");
    b.capacitor(top, ground, capacitance);
    const coil = try device.card(&b, .lrs, .{}, 1);
    coil.instance(&b, .{ top, ground }, .{ .l = inductance, .rs = series });
    return b.finish();
}
