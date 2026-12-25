//! A line without loss and what is at its ends, for the suites that run one: the decks `line_*` of `ngspice_transient.py`.
//!
//! Contents:
//! - `pub const End = union(enum)`: what is at the far end.
//! - `pub fn lined(gpa: Allocator, source: f64, end: End) !Circuit`

const Allocator = @import("std").mem.Allocator;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// What is at the far end: so many ohms, nothing, a source of 0 V, or a second line of 75 ohms and 1.1 ns back to the near end.
pub const End = union(enum) { ohms: f64, open, shorted, ring };

/// One 1 V pulse through `source` ohms into `a`, a line of 50 ohms and 1.3 ns (0.7 in a ring) from there to `b`, and `end` there. The unknowns begin with s, a, b.
pub fn lined(gpa: Allocator, source: f64, end: End) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 2, .waveform_values = 8, .resistors = 2, .batches = 1 });
    errdefer b.deinit();
    const s = b.node("s");
    const near = b.node("a");
    const far = b.node("b");
    b.voltageWaveform(s, ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 1e-9, .rise = 0.1e-9, .fall = 0.1e-9, .width = 4e-9, .period = 1 } });
    b.resistor(s, near, source);
    const lines = try device.card(&b, .line, .{}, if (end == .ring) 2 else 1);
    lines.instance(&b, .{ near, ground, far, ground }, .{ .ohms = 50, .seconds = if (end == .ring) 0.7e-9 else 1.3e-9, .absolute = if (end == .ring) 1e6 else 1 });
    switch (end) {
        .ohms => |ohms| b.resistor(far, ground, ohms),
        .open => {},
        .shorted => b.voltageSource(far, ground, 0),
        .ring => lines.instance(&b, .{ far, ground, near, ground }, .{ .ohms = 75, .seconds = 1.1e-9, .absolute = 1e6 }),
    }
    return b.finish();
}
