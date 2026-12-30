//! Suite: every pole and zero of a circuit (docs/DECISIONS.md PZ1), and those
//! nearest a point where a row asks (SS13): of ladders whose every root is a
//! closed form, real and in conjugate pairs; of many equal cells, whose one
//! pole is as many; of pencils made of the roots they have, sixteen decades
//! of them; and the same bytes for every number of workers.
//! Cites: the tridiagonal Toeplitz matrix with one end fixed and one free,
//! `2 - 2 cos((2k - 1) pi / (2N + 1))`; `src/solver/linear/dense_eigen.zig`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const stages_of = @import("stages.zig");
const pencil = @import("solver").linear.pencil;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const pz = analyses.Module(.pz);
const Complex = std.math.Complex(f64);

/// A ladder's section: a series branch of `ohms` and `henries`, `farads` to ground.
/// `slow` farads stand behind 1 kohm at the middle node.
const Section = struct { ohms: f64, henries: f64 = 0, farads: f64, slow: f64 = 0 };

/// What one pole-zero analysis gave.
const Roots = struct { plotname: []const u8, poles: []const Complex, zeros: []const Complex };

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// `sections` equal sections from a source to an open end; node `k` ends section `k`.
fn ladder(gpa: Allocator, sections: u32, section: Section) !Circuit {
    const coils = section.henries != 0;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = sections + 2, .name_bytes = 8 * (sections + 2), .voltage_sources = 1, .resistors = if (coils) 1 else sections + 1, .capacitors = sections + 1, .batches = @intFromBool(coils) });
    errdefer b.deinit();
    var label: [8]u8 = undefined;
    var from = b.node("in");
    b.voltageSource(from, ground, 1);
    const coil = if (coils) try device.card(&b, .lrs, .{}, sections) else null;
    for (1..sections + 1) |k| {
        const to = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
        if (coil) |card| card.instance(&b, .{ from, to }, .{ .l = section.henries, .rs = section.ohms }) else b.resistor(from, to, section.ohms);
        b.capacitor(to, ground, section.farads);
        if (section.slow != 0 and k == sections / 2) {
            const behind = b.node("slow");
            b.resistor(to, behind, 1e3);
            b.capacitor(behind, ground, section.slow);
        }
        from = to;
    }
    return b.finish();
}

/// What stage `k` of a closed loop drives: a picofarad in the first `equal`, then each a tenth less than the last.
fn loadOf(k: usize, equal: usize) f64 {
    return 1e-12 * if (k < equal) 1 else std.math.pow(f64, 1.1, -@as(f64, @floatFromInt(k - equal + 1)));
}

/// `stages` square-law stages with 100 ohm each in a ring; the first is `closing` strong, the others 2 mA/V^2.
fn closedLoop(gpa: Allocator, stages: u32, equal: u32, closing: f64) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 1, .name_bytes = 8 * stages, .voltage_sources = 1, .resistors = stages, .capacitors = stages, .batches = 1 });
    errdefer b.deinit();
    const supply = b.node("vdd");
    b.voltageSource(supply, ground, 1);
    var label: [8]u8 = undefined;
    const nodes = try gpa.alloc(NodeId, stages);
    defer gpa.free(nodes);
    for (nodes, 0..) |*node, k| node.* = b.node(try std.fmt.bufPrint(&label, "s{d}", .{k}));
    const card = try device.card(&b, .sql, .{ .vth = 0.5 }, stages);
    for (nodes, 0..) |drain, k| {
        card.instance(&b, .{ drain, nodes[(k + stages - 1) % stages], ground }, .{ .k = if (k == 0) closing else 2e-3 });
        b.resistor(supply, drain, 100);
        b.capacitor(drain, ground, loadOf(k, equal));
    }
    return b.finish();
}

fn rootsOf(gpa: Allocator, arena: Allocator, circuit: *const Circuit, row: pz.Params) !Roots {
    return rootsBy(gpa, arena, circuit, row, 1);
}

fn rootsBy(gpa: Allocator, arena: Allocator, circuit: *const Circuit, row: pz.Params, workers: u32) !Roots {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf("pz"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .pz = &.{row} }, .machine = &machine });
    if (report.statuses[0] != .complete) return error.Failed;
    const result = report.results[0];
    const all = try arena.alloc(Complex, result.data.len / 2);
    for (all, 0..) |*root, k| root.* = .init(result.data[2 * k], result.data[2 * k + 1]);
    var poles: usize = 0;
    for (result.varnames) |name| poles += @intFromBool(result.npoints > 0 and std.mem.startsWith(u8, name, "pole"));
    return .{ .plotname = result.plotname, .poles = all[0..poles], .zeros = all[poles..] };
}

/// The `k`th eigenvalue, from the smallest, of a ladder of `sections` seen from its source.
fn mode(sections: usize, k: usize) f64 {
    const half = std.math.pi * @as(f64, @floatFromInt(2 * k - 1)) / @as(f64, @floatFromInt(2 * (2 * sections + 1)));
    return 4 * @sin(half) * @sin(half);
}

/// Expects `got` to be `want` as sets, each within `line` of the root's size.
fn expectSame(want: []const Complex, got: []const Complex, line: f64) !void {
    errdefer std.debug.print("wanted {d}, got {d}: {any}\ngot {any}\n", .{ want.len, got.len, want[0..@min(want.len, 40)], got[0..@min(got.len, 40)] });
    try testing.expectEqual(want.len, got.len);
    var taken: [4096]bool = @splat(false);
    for (want) |root| {
        var best: usize = 0;
        var distance = std.math.inf(f64);
        for (got, 0..) |other, k| if (!taken[k] and root.sub(other).magnitude() < distance) {
            distance = root.sub(other).magnitude();
            best = k;
        };
        try testing.expect(distance <= line * root.magnitude());
        taken[best] = true;
    }
}

/// What a line of `sections` like `section` has for poles; behind the output's node, held at zero, its zeros are the rest's.
fn linePoles(arena: Allocator, sections: usize, section: Section) ![]Complex {
    if (section.henries == 0) {
        const roots = try arena.alloc(Complex, sections);
        for (roots, 1..) |*root, k| root.* = .init(-mode(sections, k) / (section.ohms * section.farads), 0);
        return roots;
    }
    const roots = try arena.alloc(Complex, 2 * sections);
    const damping = section.ohms / (2 * section.henries);
    for (0..sections) |k| {
        const swing = std.math.complex.sqrt(Complex.init(damping * damping - mode(sections, k + 1) / (section.henries * section.farads), 0));
        roots[2 * k] = Complex.init(-damping, 0).add(swing);
        roots[2 * k + 1] = Complex.init(-damping, 0).sub(swing);
    }
    return roots;
}

// ---- tests ----

test "every pole and every zero of a line of 500 sections is given, resistors or coils, damped a little or a lot" {
    // Oracle: the closed forms above (a Toeplitz matrix with one end open; with coils `s^2 L C + s r C + mode k = 0`), as sets: none
    // lost, none too many. The third line's slow modes creep and its fast ones ring. The first RC line's slowest pole is 2.5e-6 of its fastest.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]Section{ .{ .ohms = 100, .farads = 1e-15 }, .{ .ohms = 1e-3, .henries = 1e-9, .farads = 1e-12 }, .{ .ohms = 30, .henries = 1e-9, .farads = 1e-12 } }) |section| {
        const sections: u32 = if (section.henries == 0) 500 else 250;
        var circuit = try ladder(gpa, sections, section);
        defer circuit.deinit();
        const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections - 220) });
        try testing.expectEqualStrings("Pole-Zero Analysis", got.plotname);
        try expectSame(try linePoles(arena.allocator(), sections, section), got.poles, 1e-9);
        try expectSame(try linePoles(arena.allocator(), 220, section), got.zeros, 1e-9);
    }
}

test "a pencil made of its roots gives them back: 16 decades of them, pairs, and some many times; and where nobody can count them it says so" {
    // Oracle: the roots are chosen first. `A = L D U`, `B = L E U` with `D + s E` a diagonal of `a + s` and of two by two blocks
    // `[p + s, q; -q, p + s]`, whose roots are `-a` and `-p +- iq`; `L` and `U` have a unit diagonal and one more, so that no block falls out.
    // The roots ascend in size, so each entry's largest term is its own root's and the smallest keep their digits. In the last case
    // twenty blocks `[1, s; 0, 1]` stand behind the roots, which have none: rounding in the products gives them some, too fast to be anybody's.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x90175);
    const random = prng.random();
    for ([_]struct { decades: f64, copies: u32, chains: u32 = 0 }{ .{ .decades = 4, .copies = 1 }, .{ .decades = 16, .copies = 1 }, .{ .decades = 8, .copies = 9 }, .{ .decades = 8, .copies = 1, .chains = 20 } }) |case| {
        const n = 270;
        var want: [n]Complex = undefined;
        var d: [3][n]f64 = @splat(@splat(0)); // the diagonal of `D`, above it and below
        const rooted = n - 2 * case.chains;
        for (rooted..n) |row| d[0][row] = 1;
        var k: usize = 0;
        while (k < rooted) {
            const size = std.math.pow(f64, 10, case.decades * @as(f64, @floatFromInt(k)) / n);
            const pair = random.float(f64) < 0.3 and k + 2 * case.copies <= rooted;
            const angle = std.math.pi * random.float(f64) * 0.9;
            for (0..case.copies) |_| {
                if (k == rooted) break;
                if (!pair) {
                    want[k] = .init(-size, 0);
                    d[0][k] = size;
                    k += 1;
                    continue;
                }
                const s = Complex.init(-size * @cos(angle), size * @sin(angle));
                want[k..][0..2].* = .{ s, s.conjugate() };
                d[0][k..][0..2].* = .{ -s.re, -s.re };
                d[1][k] = s.im;
                d[2][k] = -s.im;
                k += 2;
            }
        }
        // Rows `i` of `L X U`, five entries wide.
        var columns: std.ArrayList(u32) = .empty;
        defer columns.deinit(gpa);
        var rows: std.ArrayList(u32) = .empty;
        defer rows.deinit(gpa);
        var values: [2]std.ArrayList(f64) = @splat(.empty);
        defer for (&values) |*plane| plane.deinit(gpa);
        var lower: [n]f64 = undefined;
        var upper: [n]f64 = undefined;
        for (&lower, &upper) |*l, *u| l.*, u.* = .{ 0.2 + 0.3 * random.float(f64), 0.2 + 0.3 * random.float(f64) };
        for (0..n) |column| {
            try columns.append(gpa, @intCast(rows.items.len));
            for (column -| 2..@min(column + 3, n)) |row| {
                var sums: [2]f64 = .{ 0, 0 };
                for ([_]usize{ row, row -% 1 }, [_]f64{ 1, lower[row] }) |i, l| for ([_]usize{ column, column -% 1 }, [_]f64{ 1, upper[column] }) |j, u| {
                    if (i >= n or j >= n) continue;
                    if (i == j) {
                        sums[0] += l * u * d[0][i];
                        if (i < rooted) sums[1] += l * u;
                    }
                    if (i + 1 == j) sums[0] += l * u * d[1][i];
                    if (i + 1 == j and i >= rooted and (i - rooted) % 2 == 0) sums[1] += l * u;
                    if (j + 1 == i) sums[0] += l * u * d[2][j];
                };
                if (sums[0] == 0 and sums[1] == 0) continue;
                try rows.append(gpa, @intCast(row));
                for (&values, sums) |*plane, sum| try plane.append(gpa, sum);
            }
        }
        try columns.append(gpa, @intCast(rows.items.len));
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var one: [1]pencil.Error!pencil.Found = undefined;
        try pencil.nearest(gpa, &.{.{ .column_starts = columns.items, .rows = rows.items, .a = values[0].items, .b = values[1].items }}, .{ .wanted = n, .pivoting = .of(.{}) }, &pool, exec.width_suggested, &one);
        const found = try one[0];
        defer gpa.free(found.roots);
        if (case.chains > 0) {
            try testing.expectEqual(null, found.counted);
            // What lies within the last quiet circle is given whole; the roots go to 1e8.
            try testing.expectEqual(std.math.inf(f64), found.apart.?[1]);
            try testing.expect(found.apart.?[0] > 1e3 and found.apart.?[0] < 1e8);
            for (found.roots) |root| if (!root.doubtful) {
                var nearest = std.math.inf(f64);
                for (want[0..rooted]) |s| nearest = @min(nearest, s.sub(root.s).magnitude());
                try testing.expect(nearest <= 1e-3 * root.s.magnitude());
            };
            continue;
        }
        try testing.expectEqual(n, found.counted);
        try testing.expectEqual(null, found.apart);
        const got = try gpa.alloc(Complex, found.roots.len);
        defer gpa.free(got);
        for (got, found.roots) |*s, root| s.* = root.s;
        try expectSame(&want, got, 1e-6);
    }
}

test "every root of a circuit, small or large, is the same bytes on 1, 3 and 16 workers" {
    // Oracle: the bytes of one worker.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // By the dense solver, whose blocks go to the cores side by side, and by windows, a block with all cores.
    for ([_]u32{ 20, 130 }) |sections| {
        var circuit = try ladder(gpa, sections, .{ .ohms = 30, .henries = 1e-9, .farads = 1e-12 });
        defer circuit.deinit();
        const row: pz.Params = .{ .source = .from(0), .output = .from(5) };
        const alone = try rootsOf(gpa, arena.allocator(), &circuit, row);
        try testing.expect(alone.poles.len > 0 and alone.zeros.len > 0);
        for ([_]u32{ 3, 16 }) |workers| {
            const many = try rootsBy(gpa, arena.allocator(), &circuit, row, workers);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.poles), std.mem.sliceAsBytes(many.poles));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.zeros), std.mem.sliceAsBytes(many.zeros));
        }
    }
}

test "the 40 poles nearest zero of an RC line of 3000 sections are its closed form's, and its zeros those of what hangs beyond the output" {
    // Oracle: the line's matrix is Toeplitz but for its open end: pole k is
    // -(4 / RC) sin^2((2k - 1) pi / (2 (2N + 1))). Held at zero, the output node cuts the
    // line: its zeros are the poles of the 1000 sections beyond. At the open end there is
    // nothing beyond, and no zero. The slowest is 7e-8 of the fastest, so an answer to
    // rounding stands to about 1e-9.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sections = 3000;
    const section: Section = .{ .ohms = 100, .farads = 1e-15 };
    var circuit = try ladder(gpa, sections, section);
    defer circuit.deinit();
    var want: [2][40]Complex = undefined;
    for (&want, [_]usize{ sections, 1000 }) |*roots, length| for (roots, 1..) |*root, k| {
        root.* = .init(-mode(length, k) / (section.ohms * section.farads), 0);
    };
    const middle = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections - 1000), .nearest = 40 });
    try expectSame(&want[0], middle.poles, 1e-8);
    try expectSame(&want[1], middle.zeros, 1e-8);
    try testing.expectEqualStrings("Pole-Zero Analysis (the 40 poles and 40 zeros nearest 0 rad/s)", middle.plotname);
    const end = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections), .nearest = 40 });
    try expectSame(&want[0], end.poles, 1e-8);
    try testing.expectEqual(0, end.zeros.len);
}

test "the poles of a lossy LC line of 1500 sections come in its closed form's pairs, none cut" {
    // Oracle: with a coil's `r + s L` in place of R, s^2 L C + s r C + mode k = 0. An odd
    // number wanted ends inside a pair, whose other half is given too.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sections = 1500;
    const section: Section = .{ .ohms = 1e-3, .henries = 1e-9, .farads = 1e-12 };
    var circuit = try ladder(gpa, sections, section);
    defer circuit.deinit();
    var want: [22]Complex = undefined;
    for (0..want.len / 2) |k| {
        const damping = section.ohms / (2 * section.henries);
        const swing = @sqrt(mode(sections, k + 1) / (section.henries * section.farads) - damping * damping);
        want[2 * k] = .init(-damping, -swing);
        want[2 * k + 1] = .init(-damping, swing);
    }
    const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections), .nearest = 21 });
    try expectSame(&want, got.poles, 1e-8);
}

test "a line of 250 sections has no finite zero at its end, and with two equal branches and a stage a double one and one in the right half plane" {
    // Oracle: by hand. What a plain line's end sees has no zero. A branch of a resistor and a capacitor to ground shorts its node at
    // `s = -1 / R C`, so two alike give that twice; and a stage whose capacitor from gate to drain feeds forward passes nothing
    // at `s = gm / C`. Three poles more: one behind each branch, and the drain's.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sections = 250;
    var plain = try ladder(gpa, sections, .{ .ohms = 100, .farads = 1e-15 });
    defer plain.deinit();
    const none = try rootsOf(gpa, arena.allocator(), &plain, .{ .source = .from(0), .output = .from(sections) });
    try testing.expectEqualStrings("Pole-Zero Analysis", none.plotname);
    try testing.expectEqual(0, none.zeros.len);
    try testing.expectEqual(sections, none.poles.len);
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = sections + 5, .name_bytes = 8 * (sections + 5), .voltage_sources = 1, .resistors = sections + 3, .capacitors = sections + 3, .batches = 1 });
        errdefer b.deinit();
        var label: [8]u8 = undefined;
        var from = b.node("in");
        b.voltageSource(from, ground, 1);
        const words = try device.prepare(gpa, .vccs, &.{.{ .name = "gain", .value = 1e-3 }}, &.{});
        defer gpa.free(words);
        const stage = try device.productionCard(&b, .vccs, words, 1);
        for (1..sections + 1) |k| {
            const to = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
            b.resistor(from, to, 100);
            b.capacitor(to, ground, 1e-15);
            from = to;
            if (k == 60 or k == 90) {
                const behind = b.node(try std.fmt.bufPrint(&label, "b{d}", .{k}));
                b.resistor(to, behind, 1e4);
                b.capacitor(behind, ground, 1e-13);
            }
            if (k == 180) {
                from = b.node("drain");
                try stage.instance(&b, &.{ from, ground, to, ground }, &.{});
                b.resistor(from, ground, 1e3);
                b.capacitor(to, from, 1e-14);
            }
        }
        break :built try b.finish();
    };
    defer circuit.deinit();
    const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections + 3) });
    try testing.expectEqualStrings("Pole-Zero Analysis", got.plotname);
    try expectSame(&.{ .init(-1e9, 0), .init(-1e9, 0), .init(1e11, 0) }, got.zeros, 1e-6);
    try testing.expectEqual(sections + 3, got.poles.len);
}

test "a pole that 250 equal cells share is found as often as it is asked for, and all 250 times" {
    // Oracle: by hand: each cell is R and C from the source, -1 / RC; one more cell ten times slower. Behind a resistor of their own,
    // where all cells are one block, the cells move against each other as before, 249 times, and together with the rail's
    // capacitor by the two roots of `s^2 T t + s (T + t + 251 r C) + 1`, `T` a cell's product and `t` the rail's.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 252, .name_bytes = 8 * 252, .voltage_sources = 1, .resistors = 251, .capacitors = 251 });
        errdefer b.deinit();
        const in = b.node("in");
        b.voltageSource(in, ground, 1);
        var label: [8]u8 = undefined;
        for (0..251) |k| {
            const node: NodeId = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
            b.resistor(in, node, 1e3);
            b.capacitor(node, ground, if (k == 7) 1e-11 else 1e-12);
        }
        break :built try b.finish();
    };
    defer circuit.deinit();
    var want: [12]Complex = @splat(.init(-1e9, 0));
    want[0] = .init(-1e8, 0);
    const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(5), .nearest = 12 });
    try expectSame(&want, got.poles, 1e-9);
    const every = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(5) });
    var all: [251]Complex = @splat(.init(-1e9, 0));
    all[0] = .init(-1e8, 0);
    try expectSame(&all, every.poles, 1e-9);

    var railed = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 254, .name_bytes = 8 * 254, .voltage_sources = 1, .resistors = 252, .capacitors = 252 });
        errdefer b.deinit();
        const in = b.node("in");
        const shared_node = b.node("rail");
        b.voltageSource(in, ground, 1);
        b.resistor(in, shared_node, 10);
        b.capacitor(shared_node, ground, 1e-12);
        var label: [8]u8 = undefined;
        for (0..251) |k| {
            const node: NodeId = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
            b.resistor(shared_node, node, 1e3);
            b.capacitor(node, ground, 1e-12);
        }
        break :built try b.finish();
    };
    defer railed.deinit();
    const cell: f64 = 1e-9;
    const rail: f64 = 1e-11;
    const middle = (cell + rail + 251.0 * 10 * 1e-12) / (2 * cell * rail);
    var together: [252]Complex = @splat(.init(-1e9, 0));
    together[0] = .init(-middle - @sqrt(middle * middle - 1 / (cell * rail)), 0);
    together[1] = .init(1 / (cell * rail) / together[0].re, 0);
    const shared = try rootsOf(gpa, arena.allocator(), &railed, .{ .source = .from(0), .output = .from(1) });
    try expectSame(&together, shared.poles, 1e-9);
    // Held at zero, the rail leaves each cell alone.
    try expectSame(@as(*const [251]Complex, &@splat(.init(-1e9, 0))), shared.zeros, 1e-9);
}

test "poles or zeros that are not found are named in the plot" {
    // Oracle: by hand, from what `run` writes before the roots, of the poles and then of the zeros: how many are given, -1 for a search that
    // does not converge, how many there are, and the sizes between which the two differ.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try ladder(testing.allocator, 3, .{ .ohms = 1e3, .farads = 1e-12 });
    defer circuit.deinit();
    const none = [_]f64{ 0, 0, 0, 0 };
    for ([_]struct { []const f64, []const u8, u32 }{
        .{ &(.{ -1, 0, 0, 0 } ++ none), "Pole-Zero Analysis (the poles are not found: their search does not converge)", 0 },
        .{ &(.{ 1, 1, 0, 0 } ++ .{ -1, 0, 0, 0 } ++ .{ -5, 0, 0 }), "Pole-Zero Analysis (the zeros are not found: their search does not converge)", 1 },
        .{ &(.{ 1, 3, 1e6, 1e8 } ++ none ++ .{ -5, 0, 0 }), "Pole-Zero Analysis (1 poles are given and 3 are counted: they differ between 1e6 and 1e8 rad/s)", 1 },
        .{ &(.{ 0, 250, 0, 1e9 } ++ none), "Pole-Zero Analysis (0 poles are given and 250 are counted: they differ between 0e0 and 1e9 rad/s)", 0 },
        .{ &(none ++ .{ 1, 0, 0, 1e3 } ++ .{ -5, 0, 0 }), "Pole-Zero Analysis (1 zeros are given and 0 are counted: they differ between 0e0 and 1e3 rad/s)", 1 },
        .{ &(.{ 1, -1, 1e8, std.math.inf(f64) } ++ none ++ .{ -5, 0, 0 }), "Pole-Zero Analysis (the poles may not be all between 1e8 and inf rad/s)", 1 },
        .{ &(.{ 1, 1, 1e8, 1e9 } ++ none ++ .{ -5, 0, 0 }), "Pole-Zero Analysis (1 poles are given and counted, but the determinant has some elsewhere between 1e8 and 1e9 rad/s)", 1 },
        .{ &(none ++ none), "Pole-Zero Analysis", 0 },
        .{ &.{}, "Pole-Zero Analysis", 0 },
    }) |case| {
        const result = try pz.publish(arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(1) }, case[0], &.{});
        try testing.expectEqualStrings(case[1], result.plotname);
        try testing.expectEqual(case[2], result.npoints);
        try testing.expectEqual(1, result.varnames.len);
    }
}

test "the nearest are the nearest of every root" {
    // Oracle: every root, which the dense QR gives of each block (`dense_eigen`), an algorithm
    // of its own, sorted by distance: an LC line of 60 sections, and five inverting stages with two of them
    // bridged, whose zeros stand on both sides. Around a point of its own too.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var line = try ladder(gpa, 60, .{ .ohms = 0.5, .henries = 1e-9, .farads = 1e-12 });
    defer line.deinit();
    // The same with a farad to ground behind 1 kohm at its middle: one root at a thousandth of a radian a second, the others from 1e7 on.
    var slowed = try ladder(gpa, 150, .{ .ohms = 1e3, .farads = 1e-15, .slow = 1 });
    defer slowed.deinit();
    var amplifier = try stages_of.amplifier(gpa, true);
    defer amplifier.deinit();
    const Case = struct { circuit: *const Circuit, source: u32, output: u32, nearest: u16, around: f64 };
    for ([_]Case{
        .{ .circuit = &line, .source = 0, .output = 40, .nearest = 14, .around = 0 },
        .{ .circuit = &line, .source = 0, .output = 40, .nearest = 9, .around = 3e10 },
        .{ .circuit = &slowed, .source = 0, .output = 40, .nearest = 12, .around = 0 },
        .{ .circuit = &amplifier, .source = 1, .output = 6, .nearest = 3, .around = 0 },
        .{ .circuit = &amplifier, .source = 1, .output = 6, .nearest = 2, .around = -4e9 },
    }) |case| {
        const all = try rootsOf(gpa, arena.allocator(), case.circuit, .{ .source = .from(case.source), .output = .from(case.output) });
        const near = try rootsOf(gpa, arena.allocator(), case.circuit, .{ .source = .from(case.source), .output = .from(case.output), .nearest = case.nearest, .around = case.around });
        for ([_][]const Complex{ all.poles, all.zeros }, [_][]const Complex{ near.poles, near.zeros }) |whole, got| {
            const sorted = try arena.allocator().dupe(Complex, whole);
            std.mem.sort(Complex, sorted, case.around, struct {
                fn nearer(around: f64, x: Complex, y: Complex) bool {
                    return x.sub(.init(around, 0)).magnitude() < y.sub(.init(around, 0)).magnitude();
                }
            }.nearer);
            try testing.expect(got.len >= @min(case.nearest, whole.len));
            try expectSame(sorted[0..got.len], got, 1e-7);
        }
    }
}

test "in a closed loop of 250 stages every pole is given, four equal ones and a circulant's too, and a ring of rounding is told" {
    // Oracle: by hand: stage k passes a tenth of its gate's voltage to a pole at -1 / (R C_k), and the last hardly reaches the first, so
    // the poles are the stages' own: four alike, which come out of rounding some 1e-5 apart, then each a tenth faster than the last.
    // Equal all round, the loop's matrix is a circulant, `(1 - 0.1 w) / R C`, `w^250 = 1`. Where all are alike and the loop hardly closes,
    // rounding puts them a tenth of the pole away from it: no answer is the right one, and the plot's name says that it is none.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const stages = 250;
    const Loop = struct { equal: u32, closing: f64, line: ?f64 };
    for ([_]Loop{ .{ .equal = 4, .closing = 2e-63, .line = 1e-4 }, .{ .equal = stages, .closing = 2e-3, .line = 1e-8 }, .{ .equal = stages, .closing = 2e-63, .line = null } }) |loop| {
        var want: [stages]Complex = undefined;
        for (&want, 0..) |*root, k| root.* = .init(-1 / (100 * loadOf(k, loop.equal)), 0);
        var circuit = try closedLoop(gpa, stages, loop.equal, loop.closing);
        defer circuit.deinit();
        const got = rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(1) }) catch |err| {
            try testing.expect(loop.line == null and err == error.Failed);
            continue;
        };
        const told = std.mem.find(u8, got.plotname, "250 are counted") != null;
        try testing.expectEqual(loop.line == null, told);
        const line = loop.line orelse continue;
        // All alike: the gates stand at 0.5 + u with u + 0.1 u^2 = 0.5, and a stage passes 0.2 u.
        const share = @sqrt(1.2) - 1;
        if (loop.equal == stages) for (&want, 0..) |*root, k| {
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(k)) / stages;
            root.* = .init(-1e10 * (1 - share * @cos(angle)), 1e10 * share * @sin(angle));
        };
        try expectSame(&want, got.poles, line);
    }
}

test "a small loop of 149 equal stages that hardly closes says that its ring of poles is rounding's, and one that closes says nothing" {
    // Oracle: by hand, as above: one pole 149 times, of which the dense path makes a ring; and a circulant's, a ring that is one. Both are
    // 149 poles, so the count alone holds for both.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]f64{ 2e-63, 2e-3 }) |closing| {
        var circuit = try closedLoop(gpa, 149, 149, closing);
        defer circuit.deinit();
        const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(1) });
        try testing.expectEqual(149, got.poles.len);
        const told = std.mem.find(u8, got.plotname, "(149 poles are given and counted, but the determinant has some elsewhere between ") != null;
        try testing.expectEqual(closing < 1e-3, told);
        if (!told) try testing.expectEqualStrings("Pole-Zero Analysis", got.plotname);
    }
}
