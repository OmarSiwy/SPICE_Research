//! Suite: one noise source in several rows of a model, each with its own
//! factor (LRM 4.6.4.6): its rows add as amplitudes, in each of the four
//! analyses that sum noise. Two rows by hand, white and flicker, which add
//! and cancel; and PSP103, PSP104 and L-UTSOI, whose gate's noise the
//! channel's partly follows, against a compiler that is not ours, and one
//! analysis against another.
//! Cites: `fixtures/shared_noise.py`; docs/DECISIONS.md NO5.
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
const small_signal = @import("small_signal");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const Sources = small_signal.noise_sources.Sources;
const fixture: []const struct { kind: []const u8, hertz: f64, total: f64, shared: f64 } = @import("fixtures/shared_noise.zon");

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The unknowns of `transistor`, in order.
const drain: core.UnknownId = .from(2);
const gate: core.UnknownId = .from(3);

/// The gains of `Sources.response` by row.
const ByRow = struct {
    gains: []const [2]f64,

    pub fn of(by: ByRow, into: u32, from: u32) [2]f64 {
        return .{ by.gains[into][0] - by.gains[from][0], by.gains[into][1] - by.gains[from][1] };
    }
};

// ---- private ----

/// The fixture's deck: its supply, its input, its drain, its gate; the resistors are the load and the gate's.
/// `load` ohms with `farads` at the drain; the pump is a sine of a nanovolt on the input. Null where the build has no such model.
fn transistor(gpa: Allocator, name: []const u8, load: f64, farads: f64, flicker: bool, pump: ?f64) !?Circuit {
    const kind = std.meta.stringToEnum(device.Kind, name) orelse return null;
    const quiet = [_]device.Parameter{ .{ .name = "nfalw", .value = 0 }, .{ .name = "nfblw", .value = 0 }, .{ .name = "nfclw", .value = 0 } };
    const soi = std.mem.eql(u8, name, "l_utsoi"); // no `lov`, and a fifth terminal, its temperature
    const given = [_]device.Parameter{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "type", .value = 1 }, .{ .name = "lov", .value = 1e-8 } };
    const card = try device.prepare(gpa, kind, given[0..if (soi) 2 else 4], if (flicker) &.{} else &quiet);
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 8, .voltage_sources = 2, .resistors = 2, .capacitors = 1, .batches = 1, .waveform_values = 8 });
    errdefer b.deinit();
    const supply, const input, const d, const g = .{ b.node("a"), b.node("x"), b.node("d"), b.node("g") };
    b.voltageSource(supply, ground, 1.2);
    if (pump) |hertz| b.voltageWaveform(input, ground, .{ .sine = .{ .offset = 0.6, .amplitude = 1e-9, .frequency = hertz } }) else b.voltageSource(input, ground, 0.6);
    b.resistor(supply, d, load);
    b.resistor(input, g, 10e3);
    if (farads > 0) b.capacitor(d, ground, farads);
    const m1 = try device.productionCard(&b, kind, card, 1);
    try m1.instance(&b, (&[_]core.circuit.NodeId{ d, g, ground, ground, ground })[0..if (soi) 5 else 4], &.{});
    return try b.finish();
}

fn session(gpa: Allocator, arena: Allocator, circuit: *const Circuit, queries: []const core.Query, parameters: run.Parameters) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 4);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = parameters, .accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12 }, .machine = &machine });
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    return report;
}

/// Two rows of one source into the unknowns 0 and 1 from ground, 2, with `densities`, signed, at one point.
fn pair(densities: *[2]f64, flicker: bool) Sources {
    const held = struct {
        var rows = [_]u32{ 0, 1 };
        var returns = [_]u32{ 2, 2 };
        var next = [_]u32{ 1, Sources.last };
        var follows = [_]bool{ false, true };
        var white = [_]bool{ false, false };
        var flickers = [_]bool{ true, true };
        var exponents = [_]f64{ 1, 1 };
    };
    return .{ .count = 2, .point_count = 1, .row = &held.rows, .return_row = &held.returns, .density = densities, .exponent = &held.exponents, .flickers = if (flicker) &held.flickers else &held.white, .follows = &held.follows, .next = &held.next, .carried = .white_and_flicker, .ground = 2 };
}

/// The sum of a noise result's device and resistor columns at `point`, but those whose names end in `without`.
fn whole(result: core.Result, point: usize, first: usize, without: []const u8) f64 {
    var sum: f64 = 0;
    for (result.varnames[first..], result.data[point * result.varnames.len ..][first..result.varnames.len]) |varname, value| {
        if (!std.mem.endsWith(u8, varname, without)) sum += value;
    }
    return sum;
}

// ---- tests ----

test "two rows of one source cancel where their factors do, white and flicker" {
    // Oracle: by hand. Factors 2 and -1 on gains g and 2g: 2g - 2g is nothing, whatever g is.
    // As two sources they would give 4 |g|^2 + 4 |g|^2 = 40.
    const gains: ByRow = .{ .gains = &.{ .{ 1, 2 }, .{ 2, 4 }, .{ 0, 0 } } };
    var densities = [2]f64{ 4, -1 };
    for ([_]bool{ false, true }) |flicker| {
        const sources = pair(&densities, flicker);
        try testing.expectEqual(0, sources.power(0, 0, gains));
    }
}

test "two rows of one flicker source add as amplitudes and fall as one over the frequency" {
    // Oracle: by hand. S = 9 with the factors 1/3 and 1: densities 1 and 9, amplitudes 1 and 3, gains 1 and i:
    // |1 + 3i|^2 = 10 at 1 Hz, for the two are at right angles; gains 1 and 1: 16, where two sources give 10;
    // the second turned round: 4. At 100 Hz a hundredth.
    var densities = [2]f64{ 1, 9 };
    const sources = pair(&densities, true);
    const fall = small_signal.flicker.at(100, sources.exponent[0]);
    try testing.expectApproxEqRel(10, sources.power(0, 0, ByRow{ .gains = &.{ .{ 1, 0 }, .{ 0, 1 }, .{ 0, 0 } } }), 1e-15);
    try testing.expectApproxEqRel(0.16, fall * sources.power(0, 0, ByRow{ .gains = &.{ .{ 1, 0 }, .{ 1, 0 }, .{ 0, 0 } } }), 1e-15);
    densities[1] = -9;
    try testing.expectApproxEqRel(0.04, fall * sources.power(0, 0, ByRow{ .gains = &.{ .{ 1, 0 }, .{ 1, 0 }, .{ 0, 0 } } }), 1e-15);
}

test "a noise that gate and channel share is another compiler's within 0.1% up to the transistor's ft, whole and by itself" {
    // Oracle: the fixture. The shared source stands on a node of its own and in the channel, by a current that is read back.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var held: u32 = 0;
    for (fixture) |row| {
        var circuit = try transistor(gpa, row.kind, 100, 0, true, null) orelse continue;
        defer circuit.deinit();
        const report = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("noise"), .params = 0 }}, .{ .op = &.{.{}}, .noise = &.{.{ .output = drain, .silent = &.{ 0, 1 }, .sweep = .{ .scale = .linear, .points = 1, .start = row.hertz, .stop = row.hertz }, .contributions = true }} });
        const result = report.results[0];
        var shared: f64 = 0;
        for (result.varnames, result.data) |varname, value| {
            if (std.mem.endsWith(u8, varname, ".igig") or std.mem.endsWith(u8, varname, ".ign_g")) shared += value;
        }
        errdefer std.debug.print("{s} at {e} Hz: {e} of which shared {e}; the other {e}, {e}\n", .{ row.kind, row.hertz, result.data[1], @sqrt(shared), row.total, row.shared });
        try testing.expectApproxEqRel(row.total, result.data[1], 1e-3);
        try testing.expectApproxEqRel(row.shared, @sqrt(shared), 1e-3);
        held += 1;
    }
    if (held == 0) return error.SkipZigTest;
}

test "a port's noise is `noise`'s there, and the noise between two ports what their correlation says" {
    // Oracle: `noise`, a sum of its own over one adjoint, at the drain, at the gate and between them:
    // |v_d - v_g|^2 = C_dd + C_gg - 2 Re C_dg. The gate's part of PSP103's noise is what correlates them.
    const gpa = testing.allocator;
    var circuit = try transistor(gpa, "psp103", 100, 0, true, null) orelse return error.SkipZigTest;
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sweep: small_signal.Sweep = .{ .scale = .linear, .points = 1, .start = 1.3e10, .stop = 1.3e10 };
    const noises = [_]core.Query{ .{ .analysis = run.tagOf("port_noise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 1 }, .{ .analysis = run.tagOf("noise"), .params = 2 } };
    const report = try session(gpa, arena.allocator(), &circuit, &noises, .{
        .op = &.{.{}},
        .port_noise = &.{.{ .ports = &.{ .{ .plus = .from(2) }, .{ .plus = .from(3) } }, .silent = &.{ 0, 1 }, .sweep = sweep }},
        .noise = &.{ .{ .output = drain, .silent = &.{ 0, 1 }, .sweep = sweep }, .{ .output = gate, .silent = &.{ 0, 1 }, .sweep = sweep }, .{ .output = drain, .against = gate, .silent = &.{ 0, 1 }, .sweep = sweep } },
    });
    const matrix = report.results[0].data; // rows of hertz, i, j, re, im
    var squares: [3]f64 = undefined;
    for (&squares, report.results[1..]) |*square, result| square.* = result.data[1] * result.data[1];
    try testing.expectApproxEqRel(squares[0], matrix[3], 1e-9);
    try testing.expectApproxEqRel(squares[1], matrix[3 * 5 + 3], 1e-9);
    try testing.expectApproxEqRel(squares[2], matrix[3] + matrix[3 * 5 + 3] - 2 * matrix[5 + 3], 1e-9);
}

test "the noise of a period in which nothing moves is `noise`'s without its flicker" {
    // Oracle: `noise` at the same frequency; a pump of a nanovolt leaves every sample of the orbit the operating point.
    const gpa = testing.allocator;
    const pump: f64 = 1e11;
    var circuit = try transistor(gpa, "psp103", 100, 0, true, pump) orelse return error.SkipZigTest;
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sweep: small_signal.Sweep = .{ .scale = .linear, .points = 1, .start = 1.3e10, .stop = 1.3e10 };
    const report = try session(gpa, arena.allocator(), &circuit, &.{ .{ .analysis = run.tagOf("pnoise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 } }, .{ .op = &.{.{}}, .pss = &.{.{ .period = 1 / pump, .harmonics = 4 }}, .pnoise = &.{.{ .output = drain, .sweep = sweep }}, .noise = &.{.{ .output = drain, .sweep = sweep, .contributions = true }} });
    try testing.expectApproxEqRel(whole(report.results[1], 0, 5, "flicker"), whole(report.results[0], 0, 2, "flicker"), 1e-6);
}

test "a PSP103 stage at rest has the variance its noise spectrum integrates to" {
    // Oracle: `noise`, a sweep of its own without time, integrated from 1 Hz to 1e16; the load of 1 kohm and
    // 1 fF passes what the gate's noise and the channel's have in common. No flicker.
    const gpa = testing.allocator;
    var circuit = try transistor(gpa, "psp103", 1e3, 1e-15, false, null) orelse return error.SkipZigTest;
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try session(gpa, arena.allocator(), &circuit, &.{ .{ .analysis = run.tagOf("tnoise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 } }, .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-8, .print_step = 1e-10 }}, .tnoise = &.{.{ .output = drain, .instants = &.{1e-8} }}, .noise = &.{.{ .output = drain, .sweep = .{ .scale = .decade, .points = 200, .start = 1, .stop = 1e16 } }} });
    const spectrum = report.results[1];
    try testing.expectApproxEqRel(spectrum.data[(spectrum.npoints - 1) * spectrum.varnames.len + 3], whole(report.results[0], 0, 2, "none"), 1e-3);
}
