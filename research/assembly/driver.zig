//! One transient assembly of a circuit, by itself: a description that
//! `research/vs-ngspice/compare.py` writes in; the counts of its slots and
//! terms by what an ideal source's elimination would do with them out and,
//! with `rounds=`, the time of each pass of `assembleTransient`, one lane,
//! one thread, on random staged values (no device is evaluated).
//!
//! Usage: `assembly-driver <description>... [rounds=<n>]`
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const described = @import("described");
const assembly = @import("assembly");
const technique = @import("techniques").Module(.charge_flux_mna);
const Circuit = core.circuit.Circuit;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    for (arguments[1..]) |argument| {
        if (std.mem.findScalar(u8, argument, '=') != null) continue;
        const text = try std.Io.Dir.cwd().readFileAlloc(init.io, argument, arena, .unlimited);
        var circuit = try described.circuitOf(init.gpa, arena, text);
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(init.gpa, &circuit);
        defer layout.deinit(init.gpa);
        var system = try technique.unknowns(init.gpa, &circuit, layout);
        defer system.deinit();
        try count(arena, std.fs.path.stem(argument), &circuit, &system);
    }
}

// ---- private ----

/// Per class of slot, what `kernel.pull.jacobian` walks there.
const Class = enum { inner, source_row, source_column, source_both };

fn count(arena: Allocator, name: []const u8, circuit: *const Circuit, system: *const technique.System) !void {
    const n = system.unknown_count;
    // A node one ideal source holds against ground, and that source's branch.
    const held = try arena.alloc(bool, n);
    @memset(held, false);
    const sources = circuit.voltage_sources;
    var grounded: u32 = 0;
    for (sources.plus, sources.minus, system.source_rows) |plus, minus, row| {
        if ((plus == core.circuit.ground) == (minus == core.circuit.ground)) continue;
        const node = Circuit.unknownOf(if (plus == core.circuit.ground) minus else plus);
        held[node.index()] = true;
        held[row] = true;
        grounded += 1;
    }
    const pattern = system.conductance.pattern;
    const class_of = try arena.alloc(Class, pattern.slotCount());
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = held[pattern.row_of[slot].index()];
        class_of[slot] = if (row and held[column]) .source_both else if (row) .source_row else if (held[column]) .source_column else .inner;
    };
    var slots: [4]u64 = @splat(0);
    var touched: [4]u64 = @splat(0);
    var terms: [4]u64 = @splat(0);
    var longest: [4]u64 = @splat(0);
    for (class_of) |class| slots[@backingInt(class)] += 1;
    for (system.jacobian.slots, 0..) |slot, k| {
        const class = @backingInt(class_of[slot]);
        const here = system.jacobian.conductance.segment_starts[k + 1] - system.jacobian.conductance.segment_starts[k] + system.jacobian.capacitance.segment_starts[k + 1] - system.jacobian.capacitance.segment_starts[k];
        touched[class] += 1;
        terms[class] += here;
        longest[class] = @max(longest[class], here);
    }
    var rows: [2]u64 = @splat(0);
    for (held, 0..) |is_held, row| for ([_][]const u32{ system.currents.iteration.segment_starts, system.charges.iteration.segment_starts }) |starts| {
        rows[@intFromBool(is_held)] += starts[row + 1] - starts[row];
    };
    var transistors: u64 = 0;
    for (circuit.batches) |batch| transistors += batch.instance_count;
    std.debug.print("{s}: {d} instances, {d} unknowns, {d} sources held to ground of {d}; linear slots {d} and {d}; row terms {d} inner, {d} held\n", .{ name, transistors, n, grounded, sources.volts.len, system.conductance.linear_slots.len, system.capacitance.linear_slots.len, rows[0], rows[1] });
    for (std.enums.values(Class)) |class| {
        const at = @backingInt(class);
        std.debug.print("  {t}: {d} slots, {d} touched, {d} terms, longest {d}\n", .{ class, slots[at], touched[at], terms[at], longest[at] });
    }
}
