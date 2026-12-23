//! One transient assembly of a circuit, by itself: a description that
//! `research/vs-ngspice/compare.py` writes in; the counts of its slots and
//! terms by what an ideal source's elimination would do with them out and,
//! with `rounds=`, the time of `assembleTransient` on the whole matrix, on
//! the one without the nodes ideal sources fix, and on that with the held
//! columns, `workers=` workers (1), `lanes=` lanes (1), the forms in turn each round, on
//! random staged values with every source at its value (no device is evaluated).
//!
//! With `passes=<n>` instead, one lane: the time of each pass over the step's
//! charges, which bound a transient's next step, `n` rounds, the past random
//! but near the charges, as where hardly a node moves.
//!
//! With `parts=<n>`, one lane: the time of forming every transistor's block, and of pulling the matrix and the rows each alone.
//!
//! Usage: `assembly-driver <description>... [rounds=<n> | passes=<n> | parts=<n>] [lanes=<n>] [workers=<n>]`
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const description = @import("description");
const exec = @import("exec");
const kernel = @import("kernel");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const technique = @import("techniques").Module(.charge_flux_mna);
const Circuit = core.circuit.Circuit;
const Form = technique.Form;
const laneIndex = core.lanes.laneIndex;

/// The most rounds, and the shortest a round's timed stretch of one form is.
const rounds_max = 256;
const stretch_ns = 200_000;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var rounds: u32 = 0;
    var lanes: u32 = 1;
    var workers: u32 = 1;
    var passes: u32 = 0;
    var parts: u32 = 0;
    for (arguments[1..]) |argument| {
        if (std.mem.cutPrefix(u8, argument, "rounds=")) |text| rounds = try std.fmt.parseInt(u32, text, 10);
        if (std.mem.cutPrefix(u8, argument, "lanes=")) |text| lanes = try std.fmt.parseInt(u32, text, 10);
        if (std.mem.cutPrefix(u8, argument, "passes=")) |text| passes = try std.fmt.parseInt(u32, text, 10);
        if (std.mem.cutPrefix(u8, argument, "parts=")) |text| parts = try std.fmt.parseInt(u32, text, 10);
        if (std.mem.cutPrefix(u8, argument, "workers=")) |text| workers = try std.fmt.parseInt(u32, text, 10);
    }
    if (@max(rounds, passes, parts) > rounds_max or lanes == 0 or workers == 0) return error.InvalidArgument;
    for (arguments[1..]) |argument| {
        if (std.mem.findScalar(u8, argument, '=') != null) continue;
        const text = try std.Io.Dir.cwd().readFileAlloc(init.io, argument, arena, .unlimited);
        var circuit = try description.build(init.gpa, try description.parse(arena, text));
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(init.gpa, &circuit);
        defer layout.deinit(init.gpa);
        var system = try technique.unknowns(init.gpa, &circuit, layout);
        defer system.deinit();
        if (parts > 0) {
            try timeParts(init, std.fs.path.stem(argument), &circuit, layout, workers, parts);
        } else if (passes > 0) {
            try timePasses(init, std.fs.path.stem(argument), &circuit, layout, &system, workers, passes);
        } else if (rounds == 0) {
            try count(arena, std.fs.path.stem(argument), &circuit, &system);
        } else try time(init, std.fs.path.stem(argument), &circuit, layout, &system, lanes, workers, rounds);
    }
}

// ---- private ----

/// Per class of slot, what `kernel.pull.jacobian` walks there.
const Class = enum { inner, source_row, source_column, source_both };

/// Times the three forms and prints each one's median, least and greatest
/// nanoseconds an assembly.
fn time(init: std.process.Init, name: []const u8, circuit: *const Circuit, layout: assembly.Layout, system: *technique.System, lanes: u32, workers: u32, rounds: u32) !void {
    const gpa = init.gpa;
    if (!try technique.reduce(system, gpa, circuit)) return error.NothingToTakeOut;
    var random: std.Random.DefaultPrng = .init(0xa55e);
    var pool: exec.Pool = try .init(gpa, init.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = init.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    var stage: assembly.Stage = try .init(gpa, circuit, layout, lanes, .none);
    defer stage.deinit(gpa);
    for (stage.cells) |*cell| cell.* = 1e-6 * (random.random().float(f64) - 0.5);
    var planes: technique.Planes = try .init(gpa, system, lanes);
    defer planes.deinit(gpa);
    const n: usize = system.unknown_count;
    const sources = circuit.voltage_sources;
    const memory = try gpa.alloc(f64, (system.conductance.pattern.slotCount() + 2 * n + 1 + sources.volts.len) * lanes);
    defer gpa.free(memory);
    const x = memory[0 .. n * lanes];
    const history = memory[n * lanes ..][0 .. n * lanes];
    const weights = memory[2 * n * lanes ..][0..lanes];
    const volts = memory[(2 * n + 1) * lanes ..][0 .. sources.volts.len * lanes];
    const jacobian_step = memory[(2 * n + 1 + sources.volts.len) * lanes ..];
    for (x) |*value| value.* = random.random().float(f64);
    for (history) |*value| value.* = 1e-6 * random.random().float(f64);
    @memset(weights, 1e12);
    for (sources.volts, 0..) |value, k| @memset(volts[k * lanes ..][0..lanes], value);
    for (system.reduced.?.split.sources) |source| for (0..lanes) |lane| {
        const value = volts[laneIndex(source.branch - sources.first_branch.index(), lane, lanes)];
        x[laneIndex(source.node, lane, lanes)] = if (source.negative) -value else value;
    };
    const width = exec.width_suggested;
    technique.stampLinear(system, circuit, stage, &planes, volts, &pool, width, site);
    technique.stampCompanion(system, &planes, weights, jacobian_step, &pool, width);
    const companion: technique.Companion = .{ .weights = weights, .jacobian_step = jacobian_step, .history = history };

    const forms = comptime std.enums.values(Form);
    var figures: [forms.len][rounds_max]f64 = undefined;
    for (0..rounds) |round| for (forms, &figures) |form, *row| {
        planes.form = form;
        var repeats: u32 = 0;
        const started: std.Io.Timestamp = .now(init.io, .awake);
        const spent = while (true) {
            technique.assembleTransient(system, stage, &planes, x, companion, &pool, width, site);
            std.mem.doNotOptimizeAway(planes.jacobian.ptr);
            repeats += 1;
            const ns = started.durationTo(.now(init.io, .awake)).nanoseconds;
            if (ns >= stretch_ns) break ns;
        };
        row[round] = @as(f64, @floatFromInt(spent)) / @as(f64, @floatFromInt(repeats));
    };
    for (forms, &figures) |form, *row| {
        const sorted = row[0..rounds];
        std.sort.pdq(f64, sorted, {}, std.sort.asc(f64));
        std.debug.print("{s} lanes {d} workers {d} {t}: {d:.0} ns an assembly ({d:.0} to {d:.0})\n", .{ name, lanes, workers, form, sorted[rounds / 2], sorted[0], sorted[rounds - 1] });
    }
}

/// Times forming the blocks, and the two pulls one without the other, on
/// the reduced system at one lane, on random cells.
fn timeParts(init: std.process.Init, name: []const u8, circuit: *const Circuit, layout: assembly.Layout, workers: u32, rounds: u32) !void {
    const gpa = init.gpa;
    var system = try technique.systemOf(gpa, circuit, layout, .{ .reduced = true, .blocks = .always });
    defer system.deinit();
    const arena = init.arena.allocator();
    var random: std.Random.DefaultPrng = .init(0xa55e);
    var pool: exec.Pool = try .init(gpa, init.io, workers);
    defer pool.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .budget);
    defer stage.deinit(gpa);
    try stage.replay(gpa, circuit, layout, .of(.{}, 1e-6), workers);
    for (stage.cells) |*cell| cell.* = 1e-6 * (random.random().float(f64) - 0.5);
    var planes: technique.Planes = try .init(gpa, &system, 1);
    defer planes.deinit(gpa);
    @memset(planes.memory, 0);
    const n: usize = system.unknown_count;
    const memory = try arena.alloc(f64, 2 * n);
    for (memory) |*value| value.* = random.random().float(f64);
    const weights = [1]f64{1e10};
    const width = exec.width_suggested;
    var transistors: u64 = 0;
    for (layout.blocked) |each| transistors += each.instance_count;
    const both = [2]*const @TypeOf(system.whole){ if (system.reduced) |*reduced| &reduced.tables else &system.whole, &system.replayed.? };
    std.debug.print("{s} workers {d}: {d} transistors with a block, {d} products; matrix words over terms {d:.2} from partials, {d:.2} from blocks, {s}\n", .{ name, workers, transistors, system.stepped.outer_slots.len, wordsOver(both[0].matrix), wordsOver(both[1].matrix), if (both[0].scattered()) "scattered" else "neighbours" });
    var figures: [5][rounds_max]f64 = undefined;
    var orders: [4]kernel.grouping.Order = undefined;
    for (both, 0..) |tables, k| orders[2 * k ..][0..2].* = .{ try kernel.grouping.inOrder(arena, tables.matrix, .empty), try kernel.grouping.inOrder(arena, .empty, tables.rows) };
    for (0..rounds) |round| for (&figures, 0..) |*row, which| {
        var repeats: u32 = 0;
        const started: std.Io.Timestamp = .now(init.io, .awake);
        const spent = while (true) {
            if (which == 4) {
                @memset(stage.block_weights, std.math.nan(f64));
                assembly.formBlocks(stage, &weights, &pool, width);
            } else {
                const tables = both[which / 2];
                const matrix: kernel.pull.Matrix = .{ .table = &tables.matrix, .base = planes.conductance_step, .out = planes.jacobian };
                const residual: kernel.pull.Residual = .{ .table = &tables.rows, .values = planes.conductance_step, .x = memory[0..n], .offset = planes.offset, .charges = .{ .offset = planes.charge_offset, .history = memory[n..], .out = planes.charge }, .out = planes.residual };
                const end = if (which % 2 == 0) tables.matrix.chunk_ends[0] else tables.rows.chunks.len;
                kernel.pull.system(&pool, width, .step, orders[which].stretch(0, end), stage.padded(), &weights, if (which % 2 == 0) matrix else null, if (which % 2 == 0) null else residual, 1);
            }
            repeats += 1;
            const ns = started.durationTo(.now(init.io, .awake)).nanoseconds;
            if (ns >= stretch_ns) break ns;
        };
        row[round] = @as(f64, @floatFromInt(spent)) / @as(f64, @floatFromInt(repeats));
    };
    for ([5][]const u8{ "matrix from partials", "rows from currents and charges", "matrix from blocks", "rows from entries", "forming all blocks and entries" }, &figures) |part, *row| {
        std.sort.pdq(f64, row[0..rounds], {}, std.sort.asc(f64));
        std.debug.print("  {s}: {d:.0} ns ({d:.0} to {d:.0})\n", .{ part, row[rounds / 2], row[0], row[rounds - 1] });
    }
}

/// The words of `table` over the terms it sums.
fn wordsOver(table: kernel.grouping.Table) f64 {
    return @as(f64, @floatFromInt(table.words.len)) / @as(f64, @floatFromInt(table.first.terms.len + table.second.terms.len));
}

/// Times the passes that a step's bound takes on the devices' charges.
fn timePasses(init: std.process.Init, name: []const u8, circuit: *const Circuit, layout: assembly.Layout, system: *const technique.System, workers: u32, rounds: u32) !void {
    const gpa = init.gpa;
    var random: std.Random.DefaultPrng = .init(0x5eb);
    var pool: exec.Pool = try .init(gpa, init.io, workers);
    defer pool.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    for (stage.cells) |*cell| cell.* = 1e-15 * (random.random().float(f64) - 0.5);
    var planes: technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    @memset(planes.memory, 0);
    var charges: assembly.StepCharges = try .init(gpa, circuit, layout, 1);
    defer charges.deinit(gpa);
    const n = system.unknown_count;
    const memory = try gpa.alloc(f64, 2 * @as(usize, n) + 1);
    defer gpa.free(memory);
    const x = memory[0 .. n + 1];
    for (x[0..n]) |*value| value.* = random.random().float(f64);
    x[n] = 0;
    const width = exec.width_suggested;
    charges.start(circuit, stage, x, &pool, width);
    const past = &charges.past;
    for ([_][]f64{ past.at[2], past.at[3] }) |plane| for (plane) |*value| {
        value.* *= 1 + 1e-9 * random.random().float(f64);
    };
    const step = [1]f64{1e-12};
    const weights = [1]f64{2e12};
    const read: [4][]const f64 = .{ &.{-2e12}, &.{0}, &.{-1}, &.{0} };
    var bound: [1]f64 = undefined;
    const Pass = enum { seed_limits, row_charges, read, history, rate, bounds };
    var figures: [6][rounds_max]f64 = undefined;
    for (0..rounds) |round| for (std.enums.values(Pass), &figures) |pass, *row| {
        var repeats: u32 = 0;
        const started: std.Io.Timestamp = .now(init.io, .awake);
        const spent = while (true) {
            switch (pass) {
                .seed_limits => assembly.seedLimits(circuit, layout, &stage, x, &pool),
                .row_charges => technique.charges(system, stage, &planes, x[0..n], memory[n + 1 ..], &pool, width),
                .read => charges.read(circuit, stage, x, past.at[0], &pool, width),
                .history => solver.integrate.companion.history(&pool, width, read, past.reads(), charges.history),
                .rate => past.rate(&weights, charges.history, &pool, width),
                .bounds => solver.integrate.policy.bounds(.trapezoid, &.{2}, .{ .charges = .{ past.at[0], past.at[1], past.at[2], past.at[3] }, .rates = .{ past.rates[0], past.rates[1] }, .steps = .{ &step, &step, &step }, .lane_count = 1 }, .{}, &bound, &pool, width),
            }
            std.mem.doNotOptimizeAway(&bound);
            repeats += 1;
            const ns = started.durationTo(.now(init.io, .awake)).nanoseconds;
            if (ns >= stretch_ns) break ns;
        };
        row[round] = @as(f64, @floatFromInt(spent)) / @as(f64, @floatFromInt(repeats));
    };
    for (std.enums.values(Pass), &figures) |pass, *row| {
        std.sort.pdq(f64, row[0..rounds], {}, std.sort.asc(f64));
        std.debug.print("{s} workers {d} {t}: {d:.0} ns ({d:.0} to {d:.0}), {d} charges\n", .{ name, workers, pass, row[rounds / 2], row[0], row[rounds - 1], past.at[0].len });
    }
}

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
