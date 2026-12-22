#!/usr/bin/env python3
"""Copies src/solver into copies/solver with one variant's edits, for the
A/B timings of the `linear` audit: variants.py <name>. Each edit is a text
that must occur in the source exactly once, so a moved source fails loudly.
`src/` is only read."""
import os, shutil, sys
here = os.path.dirname(os.path.abspath(__file__))
source = os.path.join(here, "..", "..", "..", "src", "solver")
target = os.path.join(here, "copies", "solver")
F, T, P, S = (f"linear/sparse_lu/{n}.zig" for n in ("front", "tile", "pivot", "symbolic"))
M = "linear/sparse_lu/minimum_degree.zig"

target_rows = (F, """        inline for (0..tile_rows) |row| accumulated[row] = work[@as(usize, rows[index + row]) * width ..][0..width].*;
""", """        inline for (0..tile_rows) |row| accumulated[row] = work[@as(usize, rows[index + row]) * width ..][0..width].*;
        inline for (0..tile_rows) |row| @prefetch(work.ptr + @as(usize, rows.ptr[@min(index + tile_rows + row, rows.len - 1)]) * width, .{ .rw = .write });
""")
source_columns = (F, """            const column = lower[base + index ..][0..tile_rows];
""", """            const column = lower[base + index ..][0..tile_rows];
            @prefetch(lower.ptr + base + index + 4 * tile_rows, .{});
""")
packed_divide = (T, """        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const target = @as(usize, tables.lower_steps[below]) * width + offset;
            const v = tile[target];
            tile[target] = 0;
            column_largest = largerMagnitude(T, column_largest, @abs(v));
            planes.lower[below] = v / pivot;
        }
""", """        var position: usize = tables.lower_starts[step];
        const stop = tables.lower_starts[step + 1];
        {
            const Bits = @Vector(8, @Int(.signed, @bitSizeOf(T)));
            var largest: Bits = @splat(0);
            while (position + 8 <= stop) : (position += 8) {
                var v: @Vector(8, T) = undefined;
                inline for (0..8) |k| {
                    const target = @as(usize, tables.lower_steps[position + k]) * width + offset;
                    v[k] = tile[target];
                    tile[target] = 0;
                }
                largest = @max(largest, @as(Bits, @bitCast(@abs(v))));
                planes.lower[position..][0..8].* = v / @as(@Vector(8, T), @splat(pivot));
            }
            column_largest = largerMagnitude(T, column_largest, @bitCast(@reduce(.Max, largest)));
        }
        while (position < stop) : (position += 1) {
            const target = @as(usize, tables.lower_steps[position]) * width + offset;
            const v = tile[target];
            tile[target] = 0;
            column_largest = largerMagnitude(T, column_largest, @abs(v));
            planes.lower[position] = v / pivot;
        }
""")
# One real lane's rectangle: 32 rows in four 512-bit registers, and the triangle packed.
wide_rows = (F, """    var index: usize = 0;
    while (index + width <= rows.len) : (index += width) {
""", """    var index: usize = 0;
    const wide = 8;
    const blocks = 4;
    while (index + wide * blocks <= rows.len) : (index += wide * blocks) {
        var held: [blocks]@Vector(wide, R.Scalar) = undefined;
        inline for (0..blocks) |block| inline for (0..wide) |row| {
            held[block][row] = work[rows[index + block * wide + row]];
        };
        for (bases, xs) |base, x| inline for (0..blocks) |block| {
            const l: @Vector(wide, R.Scalar) = planes.lower[base + index + block * wide ..][0..wide].*;
            held[block] -= l * @as(@Vector(wide, R.Scalar), @splat(x));
        };
        inline for (0..blocks) |block| inline for (0..wide) |row| {
            work[rows[index + block * wide + row]] = held[block][row];
        };
    }
    while (index + width <= rows.len) : (index += width) {
""")
packed_triangle = (F, """        const column = tables.lower_starts[step];
        for (0..last - step) |below| {
            const target = laneIndex(step + 1 + below, first, lane_count);
""", """        const column = tables.lower_starts[step];
        var from: usize = 0;
        if (comptime F.width == 1 and E.kind == .real) if (lane_count == 1) {
            while (from + 8 <= last - step) : (from += 8) {
                const l: @Vector(8, F.Scalar) = lower[column + from ..][0..8].*;
                const held: @Vector(8, F.Scalar) = work[step + 1 + from ..][0..8].*;
                work[step + 1 + from ..][0..8].* = held - l * @as(@Vector(8, F.Scalar), @splat(x));
            }
        };
        for (from..last - step) |below| {
            const target = laneIndex(step + 1 + below, first, lane_count);
""")
# Eight row registers for W lanes: the row dependence no longer bounds the rectangle.
lane_rows = (F, """        for (rows, 0..) |row, index| {
            const target = laneIndex(row, first, lane_count);
""", """        var at_row: usize = 0;
        if (comptime F.width > 1 and E.kind == .real) while (at_row + 8 <= rows.len) : (at_row += 8) {
            var held: [8]E.V = undefined;
            inline for (0..8) |k| held[k] = E.load(work, laneIndex(rows[at_row + k], first, lane_count));
            for (bases[0..count], xs[0..count]) |base, x| inline for (0..8) |k| {
                held[k] = E.sub(held[k], E.mul(E.load(lower, laneIndex(base + at_row + k, first, lane_count)), x));
            };
            inline for (0..8) |k| E.store(work, laneIndex(rows[at_row + k], first, lane_count), held[k]);
        };
        for (rows[at_row..], at_row..) |row, index| {
            const target = laneIndex(row, first, lane_count);
""")
pivot_targets = (P, """            for (lower_rows, walk.lower_starts[earlier]..) |below, entry| {
""", """            for (lower_rows, walk.lower_starts[earlier]..) |below, entry| {
                @prefetch(work.ptr + walk.lower_rows.items.ptr[@min(entry + 16, walk.lower_rows.items.len - 1)], .{ .rw = .write });
""")
reach_push = (S, """                    walk.cursors[depth] = if (step_of_row[child] < step) walk.lower_starts[step_of_row[child]] else 0;
                    break true;
""", """                    walk.cursors[depth] = if (step_of_row[child] < step) walk.lower_starts[step_of_row[child]] else 0;
                    @prefetch(lower.ptr + walk.cursors[depth], .{});
                    break true;
""")
reach_marks = (S, """                    const child = lower[walk.cursors[depth]];
""", """                    const child = lower[walk.cursors[depth]];
                    @prefetch(walk.mark.ptr + lower.ptr[@min(walk.cursors[depth] + 8, lower.len - 1)], .{});
""")
degree_members = (M, """        for (members[0..member_count]) |variable| {
            for (elements[element_start[variable]..][0..element_len[variable]]) |element| {
                if (live[element] == 0) continue;
                if (outside_mark""", """        for (members[0..member_count], 0..) |variable, position| {
            @prefetch(elements.ptr + element_start[members[@min(position + 4, member_count - 1)]], .{});
            for (elements[element_start[variable]..][0..element_len[variable]]) |element| {
                if (live[element] == 0) continue;
                if (outside_mark""")
R = "linear/sparse_lu/root.zig"
# The structure's and the planes' slice headers copied out of the structs the
# stores may alias, so the inner loops keep them in registers.
factor_values = (R, """            const tables = shared_context.structure;
            const thresholds""", """            const tables = shared_context.structure.*;
            const local = .{ .lower = batch.lower, .upper = batch.upper, .diagonal = batch.diagonal, .work = batch.work };
            const thresholds""")
factor_tiles = (R, "tile.refactor(f64, tile_width, tables, plan,", "tile.refactor(f64, tile_width, shared_context.structure, plan,")
factor_which = (R, """                break :failed if (bySupernodes(tables))
                    replay.refactorSupernodes(F, tables, shared_context.values, batch, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute)
                else
                    replay.refactorLanes(F, tables, shared_context.values, batch, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute);
""", """                break :failed if (bySupernodes(shared_context.structure))
                    replay.refactorSupernodes(F, tables, shared_context.values, local, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute)
                else if (LANE_TEST)
                    replay.refactorLanes(F, tables, shared_context.values, local, batch.condition, batch.growth, tables.n, 1, 0, thresholds.relative, thresholds.absolute)
                else
                    replay.refactorLanes(F, tables, shared_context.values, local, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute);
""")
trial_values = (R, "!trialHolds(batch, tables, thresholds.relative, lane)", "!trialHolds(batch, shared_context.structure, thresholds.relative, lane)")
solve_values = (R, """                    .replay => lanesOf(F, shared_context.structure, batch, shared_context.rhs, shared_context.structure.n, count, first),
""", """                    .replay => {
                        const tables = shared_context.structure.*;
                        const local = .{ .lower = batch.lower, .upper = batch.upper, .diagonal = batch.diagonal, .work = batch.work };
                        const right = shared_context.rhs;
                        if (LANE_TEST) lanesOf(F, tables, local, right, tables.n, 1, 0) else lanesOf(F, tables, local, right, tables.n, count, first);
                    },
""")
solve_structure = (R, "fn body(comptime F: type, structure: *const Symbolic, planes: anytype, right_hand_sides: anytype, count: usize, lane_count: usize, first: usize) void {", "fn body(comptime F: type, structure: anytype, planes: anytype, right_hand_sides: anytype, count: usize, lane_count: usize, first: usize) void {")
solve_which = (R, ".direct => if (bySupernodes(structure))", ".direct => if (structure.counts.widest_supernode >= front.wide_supernode)")


# Symmetric pruning (Eisenstat and Liu; KLU's kernel): a finished column's
# rows are walked only up to the first later step that ties it both ways.
prune = [
    (S, "    upper_starts: []u32,\n    lower_rows:", "    upper_starts: []u32,\n    ends: []u32,\n    pruned: []bool,\n    lower_rows:"),
    (S, "            .upper_starts = take(&rest, n + 1),\n        };", "            .upper_starts = take(&rest, n + 1),\n            .ends = try gpa.alloc(u32, n),\n            .pruned = try gpa.alloc(bool, n),\n        };"),
    (S, "        walk.lower_rows.deinit(gpa);", "        gpa.free(walk.ends);\n        gpa.free(walk.pruned);\n        walk.lower_rows.deinit(gpa);"),
    (S, "        walk.lower_starts[step] = @intCast(walk.lower_rows.items.len);\n", """        walk.lower_starts[step] = @intCast(walk.lower_rows.items.len);
        walk.pruned[step] = false;
        if (step > 0) walk.ends[step - 1] = @intCast(walk.lower_rows.items.len);
"""),
    (S, "const end = if (step_of_row[row] < step) walk.lower_starts[step_of_row[row] + 1] else 0;", "const end = if (step_of_row[row] < step) walk.ends[step_of_row[row]] else 0;"),
    (S, "            assert(walk.lower_rows.items.len - walk.lower_starts[step] < reached.len);\n", """            for (walk.upper_steps.items[walk.upper_starts[step]..]) |earlier| {
                if (walk.pruned[earlier]) continue;
                const rows_of = walk.lower_rows.items[walk.lower_starts[earlier]..walk.ends[earlier]];
                const pivot_row = row_of_column[column];
                if (std.mem.findScalar(u32, rows_of, pivot_row) == null) continue;
                var kept: usize = 0;
                for (rows_of) |*row| if (step_of_row[row.*] <= step) {
                    std.mem.swap(u32, row, &rows_of[kept]);
                    kept += 1;
                };
                walk.ends[earlier] = walk.lower_starts[earlier] + @as(u32, @intCast(kept));
                walk.pruned[earlier] = true;
            }
"""),
]


def lanes(test, edit):
    """`edit` with its lane test written in."""
    return edit[0], edit[1], edit[2].replace("LANE_TEST", test)


def locals_edits(test):
    """The slice headers as locals; `test` picks where a lane count of one is known."""
    return [factor_values, trial_values, factor_tiles, lanes(test, factor_which), lanes(test, solve_values), solve_structure, solve_which]


# Where a fresh factor's time goes: cycles in the reach, the triangular
# solve, the pivot search with L's division, and `finish`, printed at the end.
timers = [
    (P, "const none: u32 = std.math.maxInt(u32);\n", """const none: u32 = std.math.maxInt(u32);
fn ticks() u64 {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("rdtsc"
        : [low] "={eax}" (low),
          [high] "={edx}" (high),
    );
    return @as(u64, high) << 32 | low;
}
"""),
    (P, "    var largest_input: f64 = 0;\n", "    var largest_input: f64 = 0;\n    var spent: [4]u64 = @splat(0);\n    var denormal: u64 = 0;\n"),
    (P, "        walk.begin(step);\n", "        const t0 = ticks();\n        walk.begin(step);\n"),
    (P, "        // The triangular solve, by ascending step", "        const t1 = ticks();\n        spent[0] += t1 - t0;\n        // The triangular solve, by ascending step"),
    (P, "            upper.appendAssumeCapacity(x);\n", "            upper.appendAssumeCapacity(x);\n            denormal += @intFromBool(E.magnitude(x) < 1e-290);\n"),
    (P, "        // The largest candidate, the first", "        const t2 = ticks();\n        spent[1] += t2 - t1;\n        // The largest candidate, the first"),
    (P, "            E.store(work, row, E.zero());\n        }\n    }\n", "            E.store(work, row, E.zero());\n        }\n        spent[2] += ticks() - t2;\n    }\n    const t3 = ticks();\n"),
    (P, "    for (lower_order, 0..) |from, entry|", "    spent[3] += ticks() - t3;\n    std.debug.print(\"ticks reach {d} solve {d} pivot {d} finish {d} tiny U entries {d}\\n\", .{ spent[0], spent[1], spent[2], spent[3], denormal });\n    for (lower_order, 0..) |from, entry|"),
]
# The same pruning in the fresh pivoted factor: L's values move with its rows.
prune_fresh = prune + [
    (P, "    if (not_finite != 0) return error.Singular;\n", "    if (not_finite != 0) return error.Singular;\n"),
    (P, "            E.store(work, row, E.zero());\n        }\n    }\n", """            E.store(work, row, E.zero());
        }
        for (walk.upper_steps.items[upper_first..]) |earlier| {
            if (walk.pruned[earlier]) continue;
            const first_entry = walk.lower_starts[earlier];
            const rows_of = walk.lower_rows.items[first_entry..walk.ends[earlier]];
            if (std.mem.findScalar(u32, rows_of, chosen) == null) continue;
            var front: usize = 0;
            for (rows_of, 0..) |*row, offset| if (step_of_row[row.*] != none) {
                std.mem.swap(u32, row, &rows_of[front]);
                const here = E.load(lower.view(), first_entry + offset);
                E.store(lower.view(), first_entry + offset, E.load(lower.view(), first_entry + front));
                E.store(lower.view(), first_entry + front, here);
                front += 1;
            };
            walk.ends[earlier] = first_entry + @as(u32, @intCast(front));
            walk.pruned[earlier] = true;
        }
    }
"""),
]
variants = {
    "prune_fresh": prune_fresh,
    "timers": timers,
    "prune": prune,
    "locals": locals_edits("comptime F.width > 64"),
    "locals_one": locals_edits("F.width == 1 and batch.lane_count == 1"),
    "base": [],
    "tile_rows": [target_rows],
    "tile_columns": [source_columns],
    "tile_divide": [packed_divide],
    "one_lane": [wide_rows, packed_triangle],
    "lane_rows": [lane_rows],
    "pivot_targets": [pivot_targets],
    "reach": [reach_push],
    "marks": [reach_marks],
    "degree": [degree_members],
}
if __name__ == "__main__":
    shutil.rmtree(target, ignore_errors=True)
    shutil.copytree(source, target)
    for path, old, new in variants[sys.argv[1]]:
        full = os.path.join(target, path)
        text = open(full).read()
        if text.count(old) != 1:
            sys.exit(f"{sys.argv[1]}: {path} holds the text {text.count(old)} times")
        open(full, "w").write(text.replace(old, new))
