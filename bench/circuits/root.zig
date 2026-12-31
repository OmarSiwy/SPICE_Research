//! The `circuits` module: the bench's circuit generators, plain functions
//! over the public builder API (`core.circuit.Builder`, `device.card`). A
//! size in, an immutable circuit out, the same bits for the same size.
//! They use the five hand-written models, the production models of
//! `device` (the CMOS chain) and the builder's linear elements, and
//! nothing else. Imports `core` and `device`. Re-exports only.
//! Cites: build brief 4.11 (the known cases and what each stands for);
//! docs/BENCH.md (the cases that use each generator).
//!
//! Contents:
//! - `pub const supply_volts`: the supply every generator uses.
//! - `pub const Chain`, `pub const chain`: inverter chains.
//! - `pub const Ring`, `pub const Supply`, `pub const ring`, `pub const ring_supply`: ring oscillators, bare or with RC wires, on an ideal or a slow supply.
//! - `pub const kicked`: a ring's unknowns one disagreement from a logic state, a transient's start.
//! - `pub const Array`, `pub const sram`: an SRAM-like array on an RC supply mesh.
//! - `pub const Counter`, `pub const counter`: toggling flip-flops, each into an RC.
//! - `pub const digital`: the ripple counter of digital primitives, its clock and its bridge.
//! - `pub const Ladder`, `pub const ladder_drive_hertz`, `pub const drivenLadder`: a sine-driven junction ladder, a periodic steady state's workload.
//! - `pub const Wire`, `pub const ladder`, `pub const Plane`, `pub const mesh`: extracted parasitics.
//! - `pub const CmosGrid`, `pub const Feed`, `pub const cmosGrid`: a production model's inverter chains on two RC supply meshes, their wires coupled row to row.
//! - `pub const Card`, `pub const cmos_supply_volts`, `pub const CmosChain`, `pub const cmosChain`, `pub const cmosLow`: a production model's CMOS chain and its input-low state.

const cells = @import("cells.zig");
const chain_file = @import("chain.zig");
const ring_file = @import("ring.zig");
const sram_file = @import("sram.zig");
const flip_flop = @import("flip_flop.zig");
const digital_file = @import("digital.zig");
const driven = @import("driven.zig");
const parasitics = @import("parasitics.zig");
const cmos = @import("cmos.zig");
const grid = @import("grid.zig");

pub const supply_volts = cells.supply_volts;

pub const Chain = chain_file.Chain;
pub const chain = chain_file.chain;

pub const Ring = ring_file.Ring;
pub const Supply = ring_file.Supply;
pub const ring = ring_file.ring;
pub const kicked = ring_file.kicked;
pub const ring_supply = ring_file.supply_source;

pub const Array = sram_file.Array;
pub const sram = sram_file.sram;

pub const Counter = flip_flop.Counter;
pub const counter = flip_flop.counter;

/// The ripple counter of toggle primitives (`digital.zig`).
pub const digital = digital_file;

pub const Ladder = driven.Ladder;
pub const ladder_drive_hertz = driven.drive_hertz;
pub const drivenLadder = driven.ladder;

pub const Wire = parasitics.Wire;
pub const ladder = parasitics.ladder;
pub const Plane = parasitics.Plane;
pub const mesh = parasitics.mesh;

pub const Card = cmos.Card;
pub const cmos_supply_volts = cmos.supply_volts;
pub const CmosChain = cmos.CmosChain;
/// The unknowns of a CMOS chain at the logic state of a low input.
pub const cmosLow = cmos.cmosLow;
pub const cmosChain = cmos.cmosChain;

pub const CmosGrid = grid.CmosGrid;
pub const Feed = grid.Feed;
pub const cmosGrid = grid.cmosGrid;

// ---- tests ----

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;

/// Every count a test compares, read off a built circuit.
const Elements = struct {
    nodes: u32,
    unknowns: u32,
    sources: usize,
    resistors: usize,
    grounded: usize,
    coupling: usize,
    /// Instances of RT, SQL, CNL, in that order; the other two models stay at zero.
    loads: u32 = 0,
    transistors: u32 = 0,
    output_loads: u32 = 0,
    others: u32 = 0,
};

fn elementsOf(circuit: Circuit) Elements {
    var counted: Elements = .{
        .nodes = circuit.nodeCount(),
        .unknowns = circuit.unknown_count,
        .sources = circuit.voltage_sources.volts.len,
        .resistors = circuit.resistors.siemens.len,
        .grounded = circuit.grounded_capacitors.farads.len,
        .coupling = circuit.coupling_capacitors.farads.len,
    };
    for (circuit.batches) |batch| switch (device.kindOf(batch)) {
        .rt => counted.loads += batch.instance_count,
        .sql => counted.transistors += batch.instance_count,
        .cnl => counted.output_loads += batch.instance_count,
        .em1, .lrs => counted.others += batch.instance_count,
        else => counted.others += batch.instance_count,
    };
    return counted;
}

fn expectElements(expected: Elements, circuit: *Circuit) !void {
    defer circuit.deinit();
    try testing.expectEqualDeep(expected, elementsOf(circuit.*));
}

test "chain: counts drawn by hand for 3 stages" {
    // Oracle: the circuit drawn on paper: vdd, in, o0..o2 (5 nodes), two sources,
    // three inverters (a load, a transistor and an output load each). Unknowns are
    // nodes plus one branch per source.
    var bare = try chain(testing.allocator, .{ .stages = 3 });
    try expectElements(.{ .nodes = 5, .unknowns = 7, .sources = 2, .resistors = 0, .grounded = 0, .coupling = 0, .loads = 3, .transistors = 3, .output_loads = 3 }, &bare);
}

test "ring: counts drawn by hand for 3 stages, bare, wired and on the slow supply" {
    // Oracle: drawn on paper. Bare: vdd and three outputs, one source. Wired with two
    // segments: each of the three wires adds 2 nodes, 2 resistors and 2 grounded
    // capacitors. Slow: a rail node behind one resistor, with one capacitor to ground.
    var ideal = try ring(testing.allocator, .{ .stages = 3 });
    try expectElements(.{ .nodes = 4, .unknowns = 5, .sources = 1, .resistors = 0, .grounded = 0, .coupling = 0, .loads = 3, .transistors = 3, .output_loads = 3 }, &ideal);
    var wired = try ring(testing.allocator, .{ .stages = 3, .segments = 2 });
    try expectElements(.{ .nodes = 10, .unknowns = 11, .sources = 1, .resistors = 6, .grounded = 6, .coupling = 0, .loads = 3, .transistors = 3, .output_loads = 3 }, &wired);
    var slow = try ring(testing.allocator, .{ .stages = 3, .supply = .slow_rc });
    try expectElements(.{ .nodes = 5, .unknowns = 6, .sources = 1, .resistors = 1, .grounded = 1, .coupling = 0, .loads = 3, .transistors = 3, .output_loads = 3 }, &slow);
}

test "kicked: every unknown of a wired ring on the slow supply by its node's name" {
    // Oracle: the rule read off each node's name. `vdd` and `rail` at the volts, `o<k>`
    // low for even k and high for odd, `w<s>_<g>` at its driver `o<s-1>` (stage 0 reads
    // the last stage), the one branch at 0; one value per unknown.
    const gpa = testing.allocator;
    const shape: Ring = .{ .stages = 5, .segments = 2, .supply = .slow_rc };
    var circuit = try ring(gpa, shape);
    defer circuit.deinit();
    const values = try kicked(gpa, shape, 1.5);
    defer gpa.free(values);
    try testing.expectEqual(circuit.unknown_count, values.len);
    const output = struct {
        fn volts(stage: u32) f64 {
            return if (stage % 2 == 0) 0 else 1.5;
        }
    };
    for (0..circuit.nodeCount()) |node| {
        const name = circuit.nodeName(.from(node));
        const want: f64 = switch (name[0]) {
            'o' => output.volts(try std.fmt.parseInt(u32, name[1..], 10)),
            'w' => output.volts((try std.fmt.parseInt(u32, name[1..std.mem.findScalar(u8, name, '_').?], 10) + shape.stages - 1) % shape.stages),
            else => 1.5,
        };
        try testing.expectEqual(want, values[node]);
    }
    try testing.expectEqual(0, values[values.len - 1]);
}

test "sram: counts drawn by hand for a 2 x 2 array" {
    // Oracle: drawn on paper. Supply mesh 4 points (4 resistors: 2 across, 2 down,
    // 4 decaps); word-line driver 1 node; 4 bit lines of 2 rows (8 nodes, 4
    // resistors, 8 capacitors, 4 couplings, 4 precharge loads); word lines 2 rows of
    // 2 taps (4 nodes, 4 resistors, 4 capacitors); 4 cells of q and qb (8 nodes, 8
    // loads, 8 pull-downs, 8 access transistors, 8 output loads). Nodes 25, sources 2.
    var array = try sram(testing.allocator, .{ .rows = 2, .columns = 2 });
    try expectElements(.{ .nodes = 25, .unknowns = 27, .sources = 2, .resistors = 12, .grounded = 16, .coupling = 4, .loads = 12, .transistors = 16, .output_loads = 8 }, &array);
}

test "counter: counts drawn by hand for 2 flip-flops" {
    // Oracle: drawn on paper. vdd and clk; per flip-flop the inverted clock, 4 nodes
    // per latch, the RC's far end (10 nodes), one inverter and eight NOR gates (9
    // loads, 17 transistors, 9 output loads), one resistor and one capacitor.
    var two = try counter(testing.allocator, .{ .flip_flops = 2 });
    try expectElements(.{ .nodes = 22, .unknowns = 24, .sources = 2, .resistors = 2, .grounded = 2, .coupling = 0, .loads = 18, .transistors = 34, .output_loads = 18 }, &two);
}

test "the bench's sizes match the closed forms worked from the drawings" {
    // Oracle: the per-stage, per-cell and per-flip-flop counts of the drawings above,
    // multiplied out by hand for sizes the bench uses.
    var deep = try chain(testing.allocator, .{ .stages = 200 });
    try expectElements(.{ .nodes = 202, .unknowns = 204, .sources = 2, .resistors = 0, .grounded = 0, .coupling = 0, .loads = 200, .transistors = 200, .output_loads = 200 }, &deep);
    // 41 stages, 41 wires of 10 segments: 1 + 41 + 410 nodes.
    var thin = try ring(testing.allocator, .{ .stages = 41, .segments = 10 });
    try expectElements(.{ .nodes = 452, .unknowns = 453, .sources = 1, .resistors = 410, .grounded = 410, .coupling = 0, .loads = 41, .transistors = 41, .output_loads = 41 }, &thin);
    // 8 x 16 = 128 cells: 6 x 128 + 1 nodes; resistors 8*15 + 7*16 + 2*16*7 + 128.
    var thick = try sram(testing.allocator, .{ .rows = 8, .columns = 16 });
    try expectElements(.{ .nodes = 769, .unknowns = 771, .sources = 2, .resistors = 584, .grounded = 512, .coupling = 128, .loads = 288, .transistors = 512, .output_loads = 256 }, &thick);
}

test "the same size gives the same circuit, bit for bit" {
    // Oracle: a second build of the same size; every column compared as bytes.
    const gpa = testing.allocator;
    var first = try sram(gpa, .{ .rows = 3, .columns = 4 });
    defer first.deinit();
    var second = try sram(gpa, .{ .rows = 3, .columns = 4 });
    defer second.deinit();
    try testing.expectEqualSlices(u8, first.name_bytes, second.name_bytes);
    try testing.expectEqualSlices(u32, first.name_starts, second.name_starts);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(first.resistors.siemens), std.mem.sliceAsBytes(second.resistors.siemens));
    try testing.expectEqualSlices(core.circuit.NodeId, first.resistors.a, second.resistors.a);
    try testing.expectEqualSlices(core.circuit.NodeId, first.coupling_capacitors.b, second.coupling_capacitors.b);
    try testing.expectEqual(first.batches.len, second.batches.len);
    for (first.batches, second.batches) |one, other| {
        try testing.expectEqualSlices(core.circuit.NodeId, one.terminals, other.terminals);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.values), std.mem.sliceAsBytes(other.values));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.card), std.mem.sliceAsBytes(other.card));
    }
}

test "every generator frees what it allocated when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, buildAll, .{});
}

fn buildAll(gpa: std.mem.Allocator) !void {
    var bare = try chain(gpa, .{ .stages = 2 });
    defer bare.deinit();
    var wired = try ring(gpa, .{ .stages = 3, .segments = 1 });
    defer wired.deinit();
    var slow = try ring(gpa, .{ .stages = 3, .supply = .slow_rc });
    defer slow.deinit();
    var array = try sram(gpa, .{ .rows = 2, .columns = 1 });
    defer array.deinit();
    var two = try counter(gpa, .{ .flip_flops = 1 });
    defer two.deinit();
}
