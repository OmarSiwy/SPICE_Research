//! The rows of the wires at rest (`wires.zig`): a system assembled at a point in; the same with each wire held by what enters it or by its charge, the rows over
//! their sizes, out. A step in time has the charge beside the currents; at rest it stands in the same row, over `T` seconds that no circuit has lived: where
//! a current holds the wire it is nothing beside that, and where none does it is the whole equation, what the wire had with everything at 0 V. No current holds
//! a wire where none of its slopes is by a node whose volts the circuit finds, or where nobody feels the wire's level; whatever enters it then must be nothing.
//! Each row is divided by its largest slope and multiplied by 1 uS: over what a solver refuses for a pivot, and between the first and the last conductance to
//! ground that a climb steps through, which so holds a wire first and lets it go last.
//! What a wire's row misses is asked by itself (`shareOf`): within three times SPICE's `reltol` of the currents that enter, each by the volts across what it
//! comes through, for of the volts themselves a weak leak between two nodes at 5 V makes a current that it does not carry.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground); docs/DECISIONS.md C13 and C27.
//!
//! Contents:
//! - `pub const Rested = struct`: the wires of a system and where their rows lie in its matrices.
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit, wires: *const Wires, g: Pattern, charge_slots: []const u32) Allocator.Error!Rested`
//!     - `pub fn valuesNeeded(rested: *const Rested) usize`
//!     - `pub fn begin(rested: *const Rested, system: anytype, cells: []const f64, planes: anytype, x: []const f64) void`
//!     - `pub fn judge(rested: *const Rested, system: anytype, planes: anytype) void`
//!     - `pub fn apply(rested: *const Rested, system: anytype, cells: []const f64, planes: anytype, x: []const f64, accuracy: core.Accuracy) void`
//!     - `pub fn shareOf(rested: *const Rested, planes: anytype, row: usize) ?f64`
//!     - `pub fn missedBy(rested: *const Rested, planes: anytype, row: usize) f64`
//!     - `pub fn isHeld(rested: *const Rested, planes: anytype, wire: usize) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Wires = @import("wires.zig").Wires;
const Wire = @import("wires.zig").Wire;
const none = @import("wires.zig").none;
const Pattern = core.pattern.Pattern;

/// One over the seconds that a circuit has had at rest.
const resting_weight = 1e-30;
/// What a row's largest slope is made.
const row_siemens = 1e-6;
/// How many of SPICE's tolerances a wire's row may miss: a step that Newton was right to accept leaves up to three (DECISIONS C12).
const slack = 3;
/// A sum this small beside its terms is their rounding.
const nothing = 1e-13;

/// The wires of a system, and its rows that speak for them.
pub const Rested = struct {
    wires: *const Wires,
    /// Row `k`'s entries are `slots[starts[k] .. starts[k + 1]]` of `G`, in `columns`, and of `C` `farads`, `none` where that has none there.
    starts: []const u32,
    slots: []const u32,
    columns: []const u32,
    farads: []const u32,

    /// One wire's numbers of one lane, in `Planes.by_wire`.
    const Value = extern struct { began: f64, current: f64, share: f64, is_held: f64 };
    const value_len = @sizeOf(Value) / @sizeOf(f64);

    /// For a system of pattern `g`, whose slots `charge_slots` are those of `C`. Lives in `arena`.
    pub fn init(arena: Allocator, wires: *const Wires, g: Pattern, charge_slots: []const u32) Allocator.Error!Rested {
        const starts = try arena.alloc(u32, wires.list.len + 2);
        @memset(starts, 0);
        for (g.row_of) |row| if (wires.wire_of[row.index()] != none) {
            starts[wires.wire_of[row.index()] + 2] += 1;
        };
        for (starts[1..], starts[0 .. starts.len - 1]) |*end, start| end.* += start;
        const words = try arena.alloc(u32, 3 * @as(usize, starts[starts.len - 1]));
        const slots, const columns, const farads = .{ words[0 .. words.len / 3], words[words.len / 3 ..][0 .. words.len / 3], words[2 * (words.len / 3) ..] };
        var inner: u32 = 0;
        for (0..g.unknownCount()) |column| for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
            while (inner < charge_slots.len and charge_slots[inner] < slot) inner += 1;
            const wire = wires.wire_of[g.row_of[slot].index()];
            if (wire == none) continue;
            const at = &starts[wire + 1];
            slots[at.*], columns[at.*] = .{ @intCast(slot), @intCast(column) };
            farads[at.*] = if (inner < charge_slots.len and charge_slots[inner] == slot) inner else none;
            at.* += 1;
        };
        return .{ .wires = wires, .starts = starts[0 .. wires.list.len + 1], .slots = slots, .columns = columns, .farads = farads };
    }

    /// The numbers that planes of one lane keep for the wires: four each, and two an unknown to work in.
    pub fn valuesNeeded(rested: *const Rested) usize {
        return value_len * rested.wires.list.len + 2 * rested.wires.wire_of.len;
    }

    /// Takes what each wire's charge is at `x`, where the devices stand, for what it is for good. Asserts one lane.
    pub fn begin(rested: *const Rested, system: anytype, cells: []const f64, planes: anytype, x: []const f64) void {
        assert(planes.lane_count == 1);
        for (rested.wires.list, 0..) |wire, index| rested.valueOf(planes, index).* = .{ .began = chargeOf(system, cells, planes, x, wire.row), .current = 0, .share = 0, .is_held = 1 };
    }

    /// Finds which wires a current holds, by the matrix of `planes` at rest (`isHeld`). Asserts one lane.
    pub fn judge(rested: *const Rested, system: anytype, planes: anytype) void {
        assert(planes.lane_count == 1);
        for (rested.wires.list, 0..) |wire, index| rested.valueOf(planes, index).is_held = @floatFromInt(@intFromBool(rested.isMoved(planes, index) and rested.isFelt(system, planes, wire, index)));
    }

    /// The rows of the wires over those of `planes`, a system assembled at rest at `x`. Scalar: some wires, with a handful of entries each. Asserts one lane.
    pub fn apply(rested: *const Rested, system: anytype, cells: []const f64, planes: anytype, x: []const f64, accuracy: core.Accuracy) void {
        // By the matrix as it is: below, a row has its charge as well.
        rested.judge(system, planes);
        for (rested.wires.list, 0..) |wire, index| {
            const own = rested.valueOf(planes, index);
            const current = planes.residual[wire.row];
            own.current = current;
            var size = sizeOf(system, cells, planes, wire.row);
            var grounded: f64 = 0;
            var largest: f64 = 0;
            var farads: f64 = 0;
            for (rested.starts[index]..rested.starts[index + 1]) |at| {
                const column = rested.columns[at];
                const value = &planes.jacobian[rested.slots[at]];
                // A conductance counts by the volts across it, a node that steers a current by its own: which of them it is the less says. What the wire's own
                // columns have beyond all others goes to ground.
                const siemens = planes.conductance_step[rested.slots[at]];
                if (!system.voltage[column]) size += @abs(siemens * x[column]) else if (rested.wires.isOn(wire, column)) {
                    grounded += siemens;
                } else {
                    size += @abs(siemens) * @min(@abs(x[column]), @abs(x[column] - x[wire.row]));
                    grounded -= @abs(siemens);
                }
                // The volts of a source stand after one iteration: its slope would only be a large number beside small ones.
                if (own.is_held == 0 or rested.wires.known[column]) value.* = 0;
                if (rested.farads[at] == none or rested.wires.known[column]) continue;
                const by_charge = capacitanceAt(system, cells, planes, rested.farads[at]);
                farads = @max(farads, @abs(by_charge));
                value.* += resting_weight * by_charge;
                largest = @max(largest, @abs(value.*));
            }
            for (rested.slots[rested.starts[index]..rested.starts[index + 1]]) |slot| largest = @max(largest, @abs(planes.jacobian[slot]));
            size += @max(0, grounded) * @abs(x[wire.row]);
            const missing = chargeOf(system, cells, planes, x, wire.row) - own.began;
            const net = (if (own.is_held != 0) current else 0) + resting_weight * missing;
            own.share = if (own.is_held != 0)
                @abs(net) / (slack * (accuracy.reltol * size + accuracy.vntol * largest) + nothing * size)
            else
                @max(@abs(current) / (accuracy.abstol + nothing * size), @abs(missing) / (slack * farads * @max(accuracy.vntol, accuracy.reltol * @abs(x[wire.row]))));
            const scale = if (largest == 0) 1 else row_siemens / largest;
            for (rested.slots[rested.starts[index]..rested.starts[index + 1]]) |slot| planes.jacobian[slot] *= scale;
            planes.residual[wire.row] = net * scale;
        }
    }

    /// How much of what it may miss the row `row` missed at the last `apply`: null for one that is no wire's. Above 1 the point is none.
    pub fn shareOf(rested: *const Rested, planes: anytype, row: usize) ?f64 {
        const wire = rested.wires.wire_of[row];
        return if (wire == none) null else rested.valueOf(planes, wire).share;
    }

    /// The amperes that entered the wire of row `row` there. Asserts one.
    pub fn missedBy(rested: *const Rested, planes: anytype, row: usize) f64 {
        return rested.valueOf(planes, rested.wires.wire_of[row]).current;
    }

    /// Whether a current held wire `wire` at the last `judge`, and not its charge.
    pub fn isHeld(rested: *const Rested, planes: anytype, wire: usize) bool {
        return rested.valueOf(planes, wire).is_held != 0;
    }

    // ---- private ----

    fn valueOf(_: *const Rested, planes: anytype, wire: usize) *Value {
        return @ptrCast(planes.by_wire[value_len * wire ..][0..value_len]);
    }

    /// Whether what enters the wire moves with the volts of any node that the circuit finds.
    fn isMoved(rested: *const Rested, planes: anytype, wire: usize) bool {
        return for (rested.starts[wire]..rested.starts[wire + 1]) |at| {
            if (planes.jacobian[rested.slots[at]] != 0 and !rested.wires.known[rested.columns[at]]) break true;
        } else false;
    }

    /// Whether anybody feels the level of the wire: itself, against something outside, or a row that no node of it has.
    fn isFelt(rested: *const Rested, system: anytype, planes: anytype, wire: Wire, index: usize) bool {
        const nodes = rested.wires.order[wire.first..][0..wire.count];
        const n = rested.wires.wire_of.len;
        const sums, const sizes = .{ planes.by_wire[planes.by_wire.len - 2 * n ..][0..n], planes.by_wire[planes.by_wire.len - n ..] };
        const g = system.conductance.pattern;
        var felt = false;
        for ([_]bool{ true, false }) |adds| for (nodes) |column| for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
            const row = g.row_of[slot].index();
            if (adds) {
                sums[row] += planes.jacobian[slot];
                sizes[row] += @abs(planes.jacobian[slot]);
                continue;
            }
            felt = felt or @abs(sums[row]) > nothing * sizes[row] and (rested.wires.wire_of[row] == index or !rested.wires.isOn(wire, row));
            sums[row], sizes[row] = .{ 0, 0 };
        };
        return felt;
    }
};

// ---- private ----

/// The charge of row `row` at `x`.
fn chargeOf(system: anytype, cells: []const f64, planes: anytype, x: []const f64, row: u32) f64 {
    const products = system.row_charges.rows.products.?;
    var charge = planes.charge_offset[row];
    for (products.slots[products.starts[row]..products.starts[row + 1]], products.columns[products.starts[row]..products.starts[row + 1]]) |slot, column| charge += planes.capacitance_step[slot] * x[column];
    const terms = system.charges.iteration;
    for (terms.terms[terms.segment_starts[row]..terms.segment_starts[row + 1]]) |term| charge += if (term.negate) -cells[term.cell] else cells[term.cell];
    return charge;
}

/// `C` at its slot `slot`.
fn capacitanceAt(system: anytype, cells: []const f64, planes: anytype, slot: u32) f64 {
    const terms = system.capacitance_iteration;
    var farads = planes.capacitance_step[slot];
    for (terms.terms[terms.segment_starts[slot]..terms.segment_starts[slot + 1]]) |term| farads += if (term.negate) -cells[term.cell] else cells[term.cell];
    return farads;
}

/// What the devices and the sources bring to row `row`, each current by its size.
fn sizeOf(system: anytype, cells: []const f64, planes: anytype, row: u32) f64 {
    const terms = system.currents.iteration;
    var size = @abs(planes.offset[row]);
    for (terms.terms[terms.segment_starts[row]..terms.segment_starts[row + 1]]) |term| size += @abs(cells[term.cell]);
    return size;
}
