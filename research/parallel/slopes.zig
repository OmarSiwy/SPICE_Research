//! What the slopes of a search cost beside their point: one deck at a point and one more deck a parameter, that parameter
//! moved a little, in; the instructions of a whole run as the program does it, of what is kept of it, and of each slope
//! on the kept factors, and how far each measure is from the one of a whole run of the moved deck, out.
//!
//! Usage: `run-slopes <deck at the point> <deck with a parameter moved>...`
//! The decks are op-amps of `slopes.py`: a `.op`, a `.ac` whose first frequency gives the gain, one of `.noise`; output `v(out)`.
//! A slope is: the cards that differ set up again; one Newton step from the point's answer on the point's factor, the
//! devices evaluated before and behind it, and one more solve; at the four frequencies that the measures read two
//! corrections of the phasors on the point's factors, and two of the noise's adjoint; every source of noise anew.
//! Not in it: working out the expressions of the cards that differ, a few of a deck's, and the few stamps of its resistors and capacitors.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const linux = std.os.linux;
const Allocator = std.mem.Allocator;
const core = @import("core");
const advise = @import("advise");
const assembly = @import("assembly");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const small_signal = @import("small_signal");
const solver = @import("solver");
const technique = @import("technique");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = solver.linear.sparse_lu;
const Circuit = core.circuit.Circuit;
const Plane = sparse_lu.Split([]f64);

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// The frequencies the measures read: the first of the sweep, the two about the unity gain, the noise's.
const lanes = 4;

const Measures = struct { gain: f64, fu: f64, pm: f64, nin: f64, isup: f64 };

/// The instructions of this thread in user mode.
const Counter = struct {
    file: linux.fd_t,

    fn init() !Counter {
        var attributes: linux.perf_event_attr = .{ .type = .HARDWARE, .config = @backingInt(linux.PERF.COUNT.HW.INSTRUCTIONS), .flags = .{ .exclude_kernel = true, .exclude_hv = true } };
        const opened: isize = @bitCast(linux.perf_event_open(&attributes, 0, -1, -1, 0));
        if (opened < 0) return error.NoCounter;
        return .{ .file = @intCast(opened) };
    }

    fn read(counter: Counter) u64 {
        var value: u64 = 0;
        std.debug.assert(linux.read(counter.file, std.mem.asBytes(&value), 8) == 8);
        return value;
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const arena = init.arena.allocator();
    const io = init.io;
    const paths = (try init.minimal.args.toSlice(arena))[1..];
    if (paths.len < 2) return error.Usage;
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    const counter: Counter = try .init();
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    defer out.flush() catch {};

    var notes: frontend.Notes = .init(gpa);
    const machine = &advise.borrowed.machine;
    const jobs = try arena.alloc(frontend.Job, paths.len);
    const whole = try arena.alloc(Measures, paths.len);
    var x0: []const f64 = undefined;
    var hertz: [lanes]f64 = undefined;
    for (paths, jobs, whole, 0..) |path, *job, *measures, k| {
        var deck = try frontend.read(gpa, io, &pool, &notes, path);
        job.* = try deck.build(gpa, &pool, &notes, machine, .{});
        const report = try run.run(gpa, arena, io, &pool, null, job.session);
        measures.* = measured(report.results, job.built);
        if (k != 0) continue;
        x0 = resultOf(report.results, "Operating Point").data;
        hertz = frequenciesOf(report.results);
    }
    const circuit = &jobs[0].built.circuit;

    // A run as the program does it, its memory warm: the third of three.
    var deck = try frontend.read(gpa, io, &pool, &notes, paths[0]);
    var memory: run.Memory = .init(gpa, io);
    var of_run: u64 = 0;
    for (0..3) |_| {
        const before = counter.read();
        _ = try deck.simulate(&memory, arena, io, &pool, &notes, machine, Unpinned{});
        of_run = counter.read() - before;
    }

    // What the point leaves for its slopes, made anew here.
    const site: assembly.Site = .{ .io = io, .ledger = null, .worker = 0, .query = .from(0) };
    const accuracy = jobs[0].session.accuracy;
    const layout: assembly.Layout = try .init(gpa, circuit);
    const system: technique.System = try technique.unknowns(gpa, circuit, layout);
    const symbolic: sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
    const n: usize = system.unknown_count;
    const slots = system.conductance.pattern.slotCount();
    const width = exec.width_suggested;
    const output = for (0..circuit.nodeCount()) |node| {
        if (std.mem.eql(u8, circuit.nodeName(.from(node)), "out")) break node;
    } else unreachable;
    const input = for (jobs[0].built.names.sources, 0..) |source, row| {
        if (std.mem.eql(u8, source.name, "vin")) break system.source_rows[row];
    } else unreachable;
    const supply = for (jobs[0].built.names.sources, 0..) |source, row| {
        if (std.mem.eql(u8, source.name, "vdd")) break system.source_rows[row];
    } else unreachable;
    var omega: [lanes]f64 = undefined;
    for (&omega, hertz) |*w, f| w.* = 2 * std.math.pi * f;

    var at: small_signal.Linearized(technique) = try .init(gpa, circuit, layout, &system, 1);
    var sources: small_signal.noise_sources.Sources = try .init(gpa, circuit, layout, 1, .white_and_flicker);
    const values = try sparse_lu.allocatePlane(gpa, .complex, slots * lanes);
    const phasors = try sparse_lu.allocatePlane(gpa, .complex, n * lanes);
    const adjoint = try sparse_lu.allocatePlane(gpa, .complex, (n + 1) * lanes);
    const rest = try sparse_lu.allocatePlane(gpa, .complex, n * lanes);
    const moved = try sparse_lu.allocatePlane(gpa, .complex, n * lanes);
    const turned = try sparse_lu.allocatePlane(gpa, .complex, (n + 1) * lanes);
    var numeric: sparse_lu.ComplexNumeric = try .init(gpa, lanes);
    const x = try gpa.alloc(f64, n);
    const step = try gpa.alloc(f64, n);
    var words: std.ArrayList(f64) = .empty;

    var before = counter.read();
    at.set(0, x0);
    @memcpy(at.volts, circuit.voltage_sources.volts);
    at.evaluate(circuit, layout, &system, &pool, width, site);
    var order: small_signal.Order = try .init(gpa, &symbolic, at.conductance(), 0, 1, accuracy, &pool);
    fill(&system, &at, &omega, values);
    _ = try sparse_lu.factor(order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(accuracy), gpa, &pool, width);
    @memset(phasors.re, 0);
    @memset(phasors.im, 0);
    @memset(phasors.re[@as(usize, input) * lanes ..][0..lanes], -1); // `ac 1 180`
    sparse_lu.solve(&numeric, phasors, &pool, width);
    @memset(adjoint.re, 0);
    @memset(adjoint.im, 0);
    @memset(adjoint.re[output * lanes ..][0..lanes], 1);
    sparse_lu.solveTransposed(&numeric, .{ .re = adjoint.re[0 .. n * lanes], .im = adjoint.im[0 .. n * lanes] }, &pool, width);
    const of_kept = counter.read() - before;
    sources.evaluate(circuit, layout, at.x, at.stage.state.committed, &pool);
    const own = measuredAt(hertz, phasors, output, &sources, adjoint, input, x0[supply]);

    try out.print("a whole run {d}, kept of it {d}\n", .{ of_run, of_kept });
    var of_slopes: u64 = 0;
    for (jobs[1..], whole[1..], paths[1..]) |*job, there, path| {
        const other = &job.built.circuit;
        // The system holds the stamps of the resistors and capacitors: not counted, a few numbers of it differ.
        const stamped: technique.System = try technique.unknowns(gpa, other, layout);
        var parts: [5]u64 = undefined;
        before = counter.read();
        // The set-up of each card that differs, by the model's own formulas; its values are the moved deck's.
        var cards: u32 = 0;
        for (circuit.batches, other.batches) |batch, changed| {
            if (std.mem.eql(u8, std.mem.sliceAsBytes(batch.card), std.mem.sliceAsBytes(changed.card))) continue;
            cards += 1;
            try words.resize(gpa, batch.card.len);
            @memcpy(words.items, batch.card);
            try device.changeCard(batch, words.items, "w", try device.parameterOf(changed, "w"));
        }
        parts[0] = counter.read() - before;

        before = counter.read();
        at.set(0, x0);
        @memcpy(at.volts, other.voltage_sources.volts);
        at.evaluate(other, layout, &stamped, &pool, width, site);
        @memcpy(step, at.planes.residual);
        sparse_lu.solve(&order.numeric, step, &pool, width);
        for (x, x0, step) |*to, from, by| to.* = from - by;
        at.set(0, x);
        at.evaluate(other, layout, &stamped, &pool, width, site);
        @memcpy(step, at.planes.residual);
        sparse_lu.solve(&order.numeric, step, &pool, width);
        for (x, step) |*to, by| to.* -= by;
        parts[1] = counter.read() - before;

        before = counter.read();
        fill(&system, &at, &omega, values);
        @memcpy(moved.re, phasors.re);
        @memcpy(moved.im, phasors.im);
        for (0..2) |_| {
            residual(false, system.conductance.pattern, values, moved, rest);
            for (rest.re[@as(usize, input) * lanes ..][0..lanes]) |*value| value.* += 1;
            sparse_lu.solve(&numeric, rest, &pool, width);
            subtract(moved, rest);
        }
        parts[2] = counter.read() - before;

        before = counter.read();
        @memcpy(turned.re, adjoint.re);
        @memcpy(turned.im, adjoint.im);
        for (0..2) |_| {
            residual(true, system.conductance.pattern, values, turned, rest);
            for (rest.re[output * lanes ..][0..lanes]) |*value| value.* -= 1;
            sparse_lu.solveTransposed(&numeric, rest, &pool, width);
            subtract(turned, rest);
        }
        parts[3] = counter.read() - before;

        before = counter.read();
        sources.evaluate(other, layout, at.x, at.stage.state.committed, &pool);
        const found = measuredAt(hertz, moved, output, &sources, turned, input, x[supply]);
        parts[4] = counter.read() - before;

        var sum: u64 = 0;
        for (parts) |part| sum += part;
        of_slopes += sum;
        try out.print("{s}: {d} = {d} cards {d}, point {d}, phasors {d}, adjoint {d}, noise and measures {d}\n", .{ std.fs.path.stem(path), sum, cards, parts[0], parts[1], parts[2], parts[3], parts[4] });
        try out.writeAll("   slope off by");
        inline for (@typeInfo(Measures).@"struct".field_names) |name| {
            const by_runs = @field(there, name) - @field(whole[0], name);
            const here = @field(found, name) - @field(own, name);
            try out.print(" {s} {e:.1}", .{ name, @abs(here - by_runs) / @max(@abs(by_runs), 1e-9 * @abs(@field(whole[0], name))) });
        }
        try out.writeByte('\n');
    }
    const count: f64 = @floatFromInt(paths.len - 1);
    const runs = @as(f64, @floatFromInt(of_run + of_kept + of_slopes)) / @as(f64, @floatFromInt(of_run));
    try out.print("a point with {d} slopes: {d:.3} runs; one slope {d:.4}\n", .{ paths.len - 1, runs, @as(f64, @floatFromInt(of_slopes)) / count / @as(f64, @floatFromInt(of_run)) });
}

// ---- private ----

fn fill(system: *const technique.System, at: *const small_signal.Linearized(technique), omega: *const [lanes]f64, values: Plane) void {
    small_signal.admittance.fill(.{
        .point_count = 1,
        .conductance_slots = system.conductance.pattern.slotCount(),
        .conductance = at.conductance(),
        .capacitance = at.capacitance(),
        .capacitance_slots = system.capacitance_slots,
        .delays = system.delays,
    }, &@as([lanes]u32, @splat(0)), omega, values);
}

/// `Y v`, or its transposed, into `out`, every lane.
fn residual(comptime transposed: bool, pattern: core.pattern.Pattern, y: Plane, v: Plane, out: Plane) void {
    @memset(out.re, 0);
    @memset(out.im, 0);
    const Lane = @Vector(lanes, f64);
    for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        const from, const to = if (transposed) .{ row, column } else .{ column, row };
        const a: Lane, const b: Lane = .{ y.re[slot * lanes ..][0..lanes].*, y.im[slot * lanes ..][0..lanes].* };
        const c: Lane, const d: Lane = .{ v.re[from * lanes ..][0..lanes].*, v.im[from * lanes ..][0..lanes].* };
        const re, const im = .{ out.re[to * lanes ..][0..lanes], out.im[to * lanes ..][0..lanes] };
        re.* = @as(Lane, re.*) + a * c - b * d;
        im.* = @as(Lane, im.*) + a * d + b * c;
    };
}

fn subtract(from: Plane, by: Plane) void {
    for (from.re[0..by.re.len], by.re) |*to, value| to.* -= value;
    for (from.im[0..by.im.len], by.im) |*to, value| to.* -= value;
}

fn decibels(re: f64, im: f64) f64 {
    return 10 * std.math.log10(re * re + im * im);
}

/// The measures from the four frequencies.
fn measuredAt(hertz: [lanes]f64, phasors: Plane, output: usize, sources: *const small_signal.noise_sources.Sources, adjoint: Plane, input: u32, supply: f64) Measures {
    var level: [3]f64 = undefined;
    var phase: [3]f64 = undefined;
    for (&level, &phase, 0..) |*db, *angle, lane| {
        const re, const im = .{ phasors.re[laneIndex(output, lane, lanes)], phasors.im[laneIndex(output, lane, lanes)] };
        db.*, angle.* = .{ decibels(re, im), std.math.atan2(im, re) };
    }
    const share = level[1] / (level[1] - level[2]);
    var power: f64 = 0;
    for (sources.follows, 0..) |follows, source| if (!follows) {
        const here = sources.power(source, 0, small_signal.noise_sources.Gains{ .adjoint = .{ adjoint.re, adjoint.im }, .frequency = 3, .frequencies = lanes });
        power += if (sources.flickers[source]) here * small_signal.flicker.at(hertz[3], sources.exponent[source]) else here;
    };
    const re, const im = .{ adjoint.re[laneIndex(input, 3, lanes)], adjoint.im[laneIndex(input, 3, lanes)] };
    return .{ .gain = level[0], .fu = hertz[1] + share * (hertz[2] - hertz[1]), .pm = phase[1] + share * (phase[2] - phase[1]), .nin = @sqrt(power / (re * re + im * im)), .isup = -supply };
}

fn resultOf(results: []const core.Result, name: []const u8) core.Result {
    return for (results) |result| {
        if (std.mem.startsWith(u8, result.plotname, name)) break result;
    } else unreachable;
}

fn columnOf(result: core.Result, name: []const u8) usize {
    return for (result.varnames, 0..) |known, column| {
        if (std.mem.eql(u8, known, name)) break column;
    } else unreachable;
}

/// The rows of the sweep about the unity gain: the first below it, and the one before.
fn crossing(result: core.Result) usize {
    const out = columnOf(result, "v(out)");
    const stride = 2 * result.varnames.len;
    return for (1..result.npoints) |row| {
        const pair = result.data[row * stride + 2 * out ..][0..2];
        if (decibels(pair[0], pair[1]) < 0) break row;
    } else unreachable;
}

fn frequenciesOf(results: []const core.Result) [lanes]f64 {
    const ac = resultOf(results, "AC Analysis");
    const stride = 2 * ac.varnames.len;
    const row = crossing(ac);
    return .{ ac.data[0], ac.data[(row - 1) * stride], ac.data[row * stride], resultOf(results, "Noise").data[0] };
}

/// The same measures from the answers of a whole run.
fn measured(results: []const core.Result, built: anytype) Measures {
    const ac = resultOf(results, "AC Analysis");
    const out = columnOf(ac, "v(out)");
    const stride = 2 * ac.varnames.len;
    const row = crossing(ac);
    var level: [3]f64 = undefined;
    var phase: [3]f64 = undefined;
    for (&level, &phase, [3]usize{ 0, row - 1, row }) |*db, *angle, at| {
        const pair = ac.data[at * stride + 2 * out ..][0..2];
        db.*, angle.* = .{ decibels(pair[0], pair[1]), std.math.atan2(pair[1], pair[0]) };
    }
    const share = level[1] / (level[1] - level[2]);
    const from, const to = .{ ac.data[(row - 1) * stride], ac.data[row * stride] };
    const noise, const rest = .{ resultOf(results, "Noise"), resultOf(results, "Operating Point") };
    // The sources' currents stand behind the nodes.
    const supply = built.circuit.nodeCount() + for (built.names.sources, 0..) |source, at| {
        if (std.mem.eql(u8, source.name, "vdd")) break at;
    } else unreachable;
    return .{ .gain = level[0], .fu = from + share * (to - from), .pm = phase[1] + share * (phase[2] - phase[1]), .nin = noise.data[columnOf(noise, "inoise_spectrum")], .isup = -rest.data[supply] };
}
