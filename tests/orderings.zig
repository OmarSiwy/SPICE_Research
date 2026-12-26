//! Suite: the symbolic step's counts under minimum degree and nested
//! dissection on circuit structure: the bench's post-layout generators (an
//! SRAM-like array on an RC supply mesh, a ring of RC-wired inverters) and
//! one real sky130 block's pattern (`fixtures/gpio_control_block.pattern`,
//! written by `fixtures/real_pattern.py` from round 4's element lists).
//! nnz(L+U), F, the critical-path depth, the widest front and the
//! supernodes are checked against a dense bitset elimination of the
//! ordered matrix, which shares no code with the symbolic step's reach.
//! Cites: build brief 2.5 (registered item 1, "Post-layout") and 4.6;
//! round 4 `bigdesigns` REPORT section 1 (the designs).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const circuits = @import("circuits");
const sparse_lu = solver.linear.sparse_lu;
const technique = techniques.Module(.charge_flux_mna);

/// What the dense elimination counts.
const Counted = struct { nonzeros: u64, pairs: u64, depth: u32, widest_front: u32, widest_supernode: u32 };

// ---- private ----

/// Gaussian elimination without pivoting on a dense boolean copy of
/// P A Q in `symbolic`'s row and column order, rows as bitsets: each step
/// ORs its row into every later row that has an entry in its column.
fn eliminate(gpa: Allocator, pattern: core.pattern.Pattern, symbolic: *const sparse_lu.Symbolic) !Counted {
    const n: usize = symbolic.n;
    const Set = std.DynamicBitSetUnmanaged;
    const filled = try gpa.alloc(Set, n);
    defer gpa.free(filled);
    var made: usize = 0;
    defer for (filled[0..made]) |*set| set.deinit(gpa);
    for (filled) |*set| {
        set.* = try .initEmpty(gpa, n);
        made += 1;
    }
    const step_of_column = try gpa.alloc(u32, n);
    defer gpa.free(step_of_column);
    for (symbolic.column_of_step, 0..) |column, step| step_of_column[column] = @intCast(step);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        filled[symbolic.step_of_row[pattern.row_of[slot].index()]].set(step_of_column[column]);
    };
    var later: Set = try .initEmpty(gpa, n);
    defer later.deinit(gpa);
    const below = try gpa.alloc(u32, n);
    defer gpa.free(below);
    var counted: Counted = .{ .nonzeros = 0, .pairs = 0, .depth = 0, .widest_front = 0, .widest_supernode = 1 };
    for (0..n) |k| {
        if (!filled[k].isSet(k)) return error.ZeroPivot;
        // The columns after k: row k's U, ORed into each later row with an entry in column k.
        later.setRangeValue(.{ .start = 0, .end = n }, false);
        if (k + 1 < n) later.setRangeValue(.{ .start = k + 1, .end = n }, true);
        var pivot_row = try filled[k].clone(gpa);
        defer pivot_row.deinit(gpa);
        pivot_row.setIntersection(later);
        const right = pivot_row.count();
        below[k] = 0;
        for (k + 1..n) |i| if (filled[i].isSet(k)) {
            below[k] += 1;
            filled[i].setUnion(pivot_row);
        };
        counted.pairs += @as(u64, below[k]) * right;
        counted.widest_front = @max(counted.widest_front, 1 + @max(below[k], @as(u32, @intCast(right))));
    }
    for (filled) |set| counted.nonzeros += set.count();
    // Depth: step j waits on every earlier step i with U(i, j).
    const level = try gpa.alloc(u32, n);
    defer gpa.free(level);
    for (0..n) |j| {
        level[j] = 0;
        for (0..j) |i| if (filled[i].isSet(j)) {
            level[j] = @max(level[j], level[i] + 1);
        };
        counted.depth = @max(counted.depth, level[j] + 1);
    }
    // Supernodes: k - 1 and k share one when column k - 1 below is k then column k's rows.
    var width: u32 = 1;
    for (1..n) |k| {
        var nest = filled[k].isSet(k - 1);
        for (k + 1..n) |i| nest = nest and filled[i].isSet(k - 1) == filled[i].isSet(k);
        width = if (nest) width + 1 else 1;
        counted.widest_supernode = @max(counted.widest_supernode, width);
    }
    return counted;
}

/// Checks both orderings' counts on `pattern` against the dense elimination.
fn expectCounts(gpa: Allocator, pattern: core.pattern.Pattern) !void {
    for ([_]sparse_lu.Ordering{ .minimum_degree, .nested_dissection }) |ordering| {
        var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, ordering);
        defer symbolic.deinit(gpa);
        const counted = try eliminate(gpa, pattern, &symbolic);
        const counts = symbolic.counts;
        try testing.expectEqual(counted.nonzeros, counts.nonzeros);
        try testing.expectEqual(counted.pairs, counts.pairs);
        try testing.expectEqual(counted.depth, counts.depth);
        try testing.expectEqual(counted.widest_front, counts.widest_front);
        try testing.expectEqual(counted.widest_supernode, counts.widest_supernode);
    }
}

/// The Jacobian pattern of a bench generator's circuit, as the spine builds it.
fn circuitPattern(gpa: Allocator, circuit: *const core.circuit.Circuit) !struct { layout: assembly.Layout, system: technique.System } {
    var layout: assembly.Layout = try .init(gpa, circuit);
    errdefer layout.deinit(gpa);
    return .{ .layout = layout, .system = try technique.unknowns(gpa, circuit, layout) };
}

/// gpio_control_block's pattern (`fixtures/real_pattern.py`), as a `core.pattern`.
fn gpioPattern(gpa: Allocator) !core.pattern.Assembly {
    const bytes = @embedFile("fixtures/gpio_control_block.pattern");
    const words: []align(1) const u32 = std.mem.bytesAsSlice(u32, bytes);
    const n = words[0];
    const entries = words[1];
    const starts = words[2..][0 .. n + 1];
    const row_words = words[3 + n ..][0..entries];
    const rows = try gpa.alloc(core.UnknownId, entries);
    defer gpa.free(rows);
    const columns = try gpa.alloc(core.UnknownId, entries);
    defer gpa.free(columns);
    for (0..n) |column| for (starts[column]..starts[column + 1]) |entry| {
        rows[entry] = .from(row_words[entry]);
        columns[entry] = .from(column);
    };
    return core.pattern.build(gpa, n, rows, columns);
}

test "both orderings' counts equal a dense elimination's on the bench's post-layout generators" {
    // Oracle: the dense bitset elimination above, on an SRAM-like array (6 by 10 and 8 by
    // 16 cells on an RC supply mesh, coupled bit lines) and a ring of 31 inverters whose
    // wires are RC ladders of 6 segments: the structure of the thick and thin cases.
    const gpa = testing.allocator;
    var arrays = [_]core.circuit.Circuit{
        try circuits.sram(gpa, .{ .rows = 6, .columns = 10 }),
        try circuits.sram(gpa, .{ .rows = 8, .columns = 16 }),
        try circuits.ring(gpa, .{ .stages = 31, .segments = 6 }),
    };
    defer for (&arrays) |*circuit| circuit.deinit();
    for (&arrays) |*circuit| {
        var made = try circuitPattern(gpa, circuit);
        defer made.layout.deinit(gpa);
        defer made.system.deinit();
        try expectCounts(gpa, made.system.conductance.pattern);
    }
}

test "both orderings' counts equal a dense elimination's on a real sky130 block's pattern" {
    // Oracle: the dense bitset elimination above, on gpio_control_block (1,689 unknowns,
    // 12,715 entries; round 4 `bigdesigns`: 1,689 unknowns), whose structure is real
    // (extracted wires, coupling capacitors, cell transistors) and whose values are not
    // read. Minimum degree's F matches round 4's AMD count class (F/n 1,693 here).
    const gpa = testing.allocator;
    var assembled = try gpioPattern(gpa);
    defer assembled.deinit(gpa);
    try testing.expectEqual(@as(u32, 1_689), assembled.pattern.unknownCount());
    try expectCounts(gpa, assembled.pattern);
}

test "nested dissection's pairs on a real sky130 block are METIS's, within its seed spread" {
    // Oracle: METIS 5.2.1's multilevel nested dissection (pymetis 2025.2.2,
    // `nested_dissection` with default options, as round 4 `bigdesigns/lib.py` called it)
    // on the same pattern: 2,379,228 pairs, counted by `research/ordering/driver.zig`'s
    // elimination tree, which equals the symbolic step's count on this symmetric pattern
    // (`reference_orders.py`, docs/BENCH.md section 23). Minimum degree: 2,858,813. Over
    // five seeds of the bisections' generator this ordering gave 1.02 to 1.17 times
    // METIS's pairs, so the bound is 1.2 times; it must also beat minimum degree.
    const gpa = testing.allocator;
    var assembled = try gpioPattern(gpa);
    defer assembled.deinit(gpa);
    const metis_pairs: u64 = 2_379_228;
    var dissected: sparse_lu.Symbolic = try .init(gpa, assembled.pattern, .nested_dissection);
    defer dissected.deinit(gpa);
    var minimum: sparse_lu.Symbolic = try .init(gpa, assembled.pattern, .minimum_degree);
    defer minimum.deinit(gpa);
    try testing.expect(5 * dissected.counts.pairs <= 6 * metis_pairs);
    try testing.expect(dissected.counts.pairs < minimum.counts.pairs);
}
