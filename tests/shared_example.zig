//! The shared example of the research collection, built through the public
//! circuit API: a variant in, an immutable circuit out. A common-source
//! SQL stage drives an EM1 follower, which drives an LRS and CNL low-pass
//! into a load. Every suite that needs a real circuit imports this file by
//! path; the first function is the caller's code the builder API was
//! designed from.
//! Cites: circuit-sim-by-hand `00-shared-example.md` sections 1 (the
//! netlist), 5 (the variants) and 7 (the counts).
//!
//! Contents:
//! - `pub const Variant = enum`: the circuit variants of section 5 this core can build.
//! - `pub const Nodes`: the nodes of every variant, in creation order.
//!     - `pub const vdd`, `pub const g`, `pub const d`, `pub const e`, `pub const out`, `pub const in`
//! - `pub fn build(gpa: Allocator, variant: Variant) Allocator.Error!Circuit`
//! - `pub fn buildDriven(gpa: Allocator, variant: Variant, input: Shape) Allocator.Error!Circuit`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const Shape = core.circuit.waveform.Shape;

/// The circuit variants of section 5. The stimuli of that section (step,
/// tone, AM carrier) are inputs of a query, not variants of the circuit.
/// The LC oscillator needs a cubic negative-resistance device, which is
/// not one of the five models, so it is not here.
pub const Variant = enum {
    /// The netlist of section 1 at `u = 1.0 V`.
    reference,
    /// C1 replaced by a linear capacitor of its operating-point value.
    linear_c,
    /// R1 from a new input node to the gate, RF from `out` to the gate, input at -0.8 V.
    feedback,
    /// A linear 10 pF capacitor across the input source.
    cv_loop,
    /// Q1 diode-connected with C1 to ground, fed through 1 kOhm.
    diode_bench,
};

/// The nodes in creation order. `in` exists only in `feedback`, where it
/// is the sixth node; `diode_bench` has `g` (its input) and `d` (its
/// junction) alone.
pub const Nodes = struct {
    /// The 5 V supply.
    pub const vdd: NodeId = .from(0);
    /// M1's gate, driven by the input source.
    pub const g: NodeId = .from(1);
    /// M1's drain and Q1's base.
    pub const d: NodeId = .from(2);
    /// Q1's emitter, the follower's output.
    pub const e: NodeId = .from(3);
    /// The filter's output across C1 and RL.
    pub const out: NodeId = .from(4);
    /// The source end of R1 in `feedback`.
    pub const in: NodeId = .from(5);
};

/// Builds `variant`. Caller owns the circuit and must `deinit` it.
pub fn build(gpa: Allocator, variant: Variant) Allocator.Error!Circuit {
    return buildDriven(gpa, variant, .{ .constant = 1.0 });
}

/// Builds `variant` with the gate source following `input`, a stimulus of
/// section 5 (the step, the pulse train); its value at t = 0 is the
/// operating point's input. Asserts a variant whose gate is driven by its
/// own source (not `feedback` or `diode_bench` with another input).
/// Caller owns the circuit and must `deinit` it.
pub fn buildDriven(gpa: Allocator, variant: Variant, input: Shape) Allocator.Error!Circuit {
    if (variant == .diode_bench) return buildDiodeBench(gpa);
    var b: core.circuit.Builder = try .init(gpa, .{
        .nodes = 6,
        .name_bytes = 16,
        .voltage_sources = 2,
        .waveform_values = 7,
        .resistors = 2,
        .capacitors = 1,
        .batches = 6,
    });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const g = b.node("g");
    const d = b.node("d");
    const e = b.node("e");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 5.0);
    const rd = try device.card(&b, .rt, .{ .tc1 = 1e-3 }, 1);
    rd.instance(&b, .{ vdd, d }, .{ .r0 = 4e3 });
    const m1 = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05, .gamma = 2.0 / 3.0 }, 1);
    m1.instance(&b, .{ d, g, ground }, .{ .k = 2e-3 });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ vdd, d, e }, .{ .is = 1e-14 });
    const r = try device.card(&b, .rt, .{}, 2);
    r.instance(&b, .{ e, ground }, .{ .r0 = 1e3 });
    const l1 = try device.card(&b, .lrs, .{}, 1);
    l1.instance(&b, .{ e, out }, .{ .l = 1e-3, .rs = 10 });
    r.instance(&b, .{ out, ground }, .{ .r0 = 1e3 });

    switch (variant) {
        .reference, .feedback, .cv_loop => {
            const c1 = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
            c1.instance(&b, .{ out, ground }, .{ .c0 = 100e-9 });
        },
        .linear_c => b.capacitor(out, ground, 128.640e-9),
        .diode_bench => unreachable,
    }
    switch (variant) {
        .reference, .linear_c => b.voltageWaveform(g, ground, input),
        .cv_loop => {
            b.voltageWaveform(g, ground, input);
            b.capacitor(g, ground, 10e-12);
        },
        .feedback => {
            std.debug.assert(input == .constant and input.constant == 1.0);
            const in = b.node("in");
            b.voltageSource(in, ground, -0.8);
            b.resistor(in, g, 10e3);
            b.resistor(out, g, 10e3);
        },
        .diode_bench => unreachable,
    }
    return b.finish();
}

// ---- private ----

/// The diode bench: a 1 V source, 1 kOhm, and Q1 with its collector tied to
/// its base, in parallel with C1.
fn buildDiodeBench(gpa: Allocator) Allocator.Error!Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .batches = 3 });
    errdefer b.deinit();
    const in = b.node("in");
    const a = b.node("a");
    b.voltageSource(in, ground, 1.0);
    const r = try device.card(&b, .rt, .{}, 1);
    r.instance(&b, .{ in, a }, .{ .r0 = 1e3 });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ a, a, ground }, .{ .is = 1e-14 });
    const c1 = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
    c1.instance(&b, .{ a, ground }, .{ .c0 = 100e-9 });
    return b.finish();
}
