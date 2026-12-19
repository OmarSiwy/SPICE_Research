//! The logic family every generator builds from: resistor-load nMOS gates
//! on a 1.8 V supply, each output loaded by a nonlinear capacitor that
//! stands for the next gate's input. A builder and the gate's nodes in; the
//! gate's instances appended to three batches out. Only the five
//! hand-written models are used: RT is the load, SQL the transistor, CNL the
//! output load.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (RT, SQL,
//! CNL and their cards).
//!
//! Contents:
//! - `pub const supply_volts: f64`: the supply every generator uses.
//! - `pub const batch_count`: the batches `Cells.open` opens.
//! - `pub const Counts = struct`: the gates a generator places.
//! - `pub const Cells = struct`: the three batches being filled.
//!     - `pub const load_ohms`, `pub const k`, `pub const output_farads`: the gates' element values.
//!     - `pub fn open(builder: *Builder, counts: Counts) Allocator.Error!Cells`
//!     - `pub fn inverter(cells: Cells, builder: *Builder, vdd: NodeId, input: NodeId, output: NodeId) void`
//!     - `pub fn nor(cells: Cells, builder: *Builder, vdd: NodeId, a: NodeId, b: NodeId, output: NodeId) void`
//!     - `pub fn latch(cells: Cells, builder: *Builder, vdd: NodeId, q: NodeId, q_bar: NodeId, k_q: f64, k_q_bar: f64) void`
//! - `pub const Names = struct`: node names written into one stack buffer.
//!     - `pub fn of(names: *Names, prefix: []const u8, index: u32) []const u8`
//!     - `pub fn of2(names: *Names, prefix: []const u8, first: u32, second: u32) []const u8`
//! - `pub const name_bytes_max: u32`: the longest name `Names` writes.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Builder = core.circuit.Builder;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The supply every generator uses, in volts.
pub const supply_volts: f64 = 1.8;

/// The batches `Cells.open` opens: loads, transistors, output loads.
pub const batch_count = 3;

/// The longest node name `Names` writes, in bytes.
pub const name_bytes_max: u32 = 24;

/// The gates a generator places, so it opens its batches at their exact sizes.
pub const Counts = struct {
    inverters: u32 = 0,
    nors: u32 = 0,
    /// Cross-coupled storage pairs (`latch`), two loads and two transistors each.
    latches: u32 = 0,
    /// Extra transistors a generator places itself (access devices).
    transistors: u32 = 0,
    /// Extra loads a generator places itself (precharge devices).
    loads: u32 = 0,
};

/// The three batches of one generator: loads (RT), transistors (SQL),
/// output loads (CNL). Every gate output gets one output load.
pub const Cells = struct {
    loads: device.Card(.rt),
    transistors: device.Card(.sql),
    outputs: device.Card(.cnl),

    /// The resistance of every load, in ohms.
    pub const load_ohms: f64 = 20e3;
    /// The transconductance parameter of every transistor, in A/V^2.
    pub const k: f64 = 1e-3;
    /// The output load's capacitance at zero volts, in farads.
    pub const output_farads: f64 = 10e-15;

    /// Opens the three batches, each sized for exactly the gates in `counts`.
    /// Asserts that at least one gate is placed.
    pub fn open(builder: *Builder, counts: Counts) Allocator.Error!Cells {
        const gates = counts.inverters + counts.nors;
        assert(gates + counts.latches >= 1);
        const loads = gates + 2 * counts.latches + counts.loads;
        const transistors = counts.inverters + 2 * counts.nors + 2 * counts.latches + counts.transistors;
        const outputs = gates + 2 * counts.latches;
        const cells: Cells = .{
            .loads = try device.card(builder, .rt, .{}, loads),
            .transistors = try device.card(builder, .sql, .{ .vth = 0.5, .lambda = 0.05 }, transistors),
            .outputs = try device.card(builder, .cnl, .{ .a = 0.1 }, outputs),
        };
        assert(transistors >= loads - counts.loads);
        return cells;
    }

    /// Places an inverter from `input` to `output` on supply node `vdd`.
    pub fn inverter(cells: Cells, builder: *Builder, vdd: NodeId, input: NodeId, output: NodeId) void {
        assert(input != output);
        assert(vdd != output);
        cells.loads.instance(builder, .{ vdd, output }, .{ .r0 = load_ohms });
        cells.transistors.instance(builder, .{ output, input, ground }, .{ .k = k });
        cells.outputs.instance(builder, .{ output, ground }, .{ .c0 = output_farads });
    }

    /// Places a two-input NOR of `a` and `b` into `output` on supply node `vdd`.
    pub fn nor(cells: Cells, builder: *Builder, vdd: NodeId, a: NodeId, b: NodeId, output: NodeId) void {
        assert(a != output);
        assert(b != output);
        cells.loads.instance(builder, .{ vdd, output }, .{ .r0 = load_ohms });
        cells.transistors.instance(builder, .{ output, a, ground }, .{ .k = k });
        cells.transistors.instance(builder, .{ output, b, ground }, .{ .k = k });
        cells.outputs.instance(builder, .{ output, ground }, .{ .c0 = output_farads });
    }

    /// Places a storage pair: two inverters, each driving the other's input,
    /// whose pull-downs have transconductance `k_q` (pulling `q`) and
    /// `k_q_bar` (pulling `q_bar`). Unequal values decide which state the
    /// pair settles in.
    pub fn latch(cells: Cells, builder: *Builder, vdd: NodeId, q: NodeId, q_bar: NodeId, k_q: f64, k_q_bar: f64) void {
        assert(q != q_bar);
        assert(k_q > 0);
        assert(k_q_bar > 0);
        cells.loads.instance(builder, .{ vdd, q }, .{ .r0 = load_ohms });
        cells.loads.instance(builder, .{ vdd, q_bar }, .{ .r0 = load_ohms });
        cells.transistors.instance(builder, .{ q, q_bar, ground }, .{ .k = k_q });
        cells.transistors.instance(builder, .{ q_bar, q, ground }, .{ .k = k_q_bar });
        cells.outputs.instance(builder, .{ q, ground }, .{ .c0 = output_farads });
        cells.outputs.instance(builder, .{ q_bar, ground }, .{ .c0 = output_farads });
    }
};

/// Node names, written one at a time into a buffer the builder copies from.
pub const Names = struct {
    buffer: [name_bytes_max]u8 = undefined,

    /// The name `<prefix><index>`, valid until the next call.
    /// Asserts that it fits `name_bytes_max`.
    pub fn of(names: *Names, prefix: []const u8, index: u32) []const u8 {
        assert(prefix.len + 10 <= name_bytes_max);
        const written = std.fmt.bufPrint(&names.buffer, "{s}{d}", .{ prefix, index }) catch unreachable;
        assert(written.len <= name_bytes_max);
        return written;
    }

    /// The name `<prefix><first>_<second>`, valid until the next call.
    /// Asserts that it fits `name_bytes_max`.
    pub fn of2(names: *Names, prefix: []const u8, first: u32, second: u32) []const u8 {
        assert(prefix.len + 21 <= name_bytes_max);
        const written = std.fmt.bufPrint(&names.buffer, "{s}{d}_{d}", .{ prefix, first, second }) catch unreachable;
        assert(written.len <= name_bytes_max);
        return written;
    }
};
