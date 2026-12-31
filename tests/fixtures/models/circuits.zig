//! The production models' operating-point fixture as circuits: `models.zon`
//! (written by `generate.py` with the decks beside it) and the cards of
//! `tests/cards/` in; a circuit per fixture entry, built through the public
//! builder, and its operating point checked against ngspice's out. Shared
//! by `tests/models.zig` and the known-gap checks.
//! Cites: `generate.py` (the oracles and their tolerances); docs/TESTING.md.
//!
//! Contents:
//! - `pub const Card = struct`: a card of `tests/cards/`.
//! - `pub const cards`: the cards the fixture names.
//! - `pub const Example = struct`: one circuit of the fixture.
//! - `pub const fixture`: `models.zon`.
//! - `pub const tight: core.Accuracy`: the core's accuracy in the comparison.
//! - `pub const has_images`: whether any kernel of this build has an image for a card.
//! - `pub fn isBare(name: []const u8) bool`
//! - `pub fn exampleNamed(name: []const u8, oracle: []const u8) Example`
//! - `pub fn expectOperatingPoint(gpa: Allocator, pool: *exec.Pool, example: Example) anyerror!void`
//! - `pub fn build(gpa: Allocator, example: Example) !Circuit`, `pub fn buildBare(gpa: Allocator, example: Example) !Circuit`
//! - `pub fn operatingPoint(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool) !core.Result`
//! - `pub fn operatingPointOn(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool, rung: *continuation.Rung) !core.Result`
//! - `pub fn voltageOf(result: core.Result, name: []const u8) f64`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const continuation = @import("nonlinear").continuation;
const Circuit = core.circuit.Circuit;
const Builder = core.circuit.Builder;
const ground = core.circuit.ground;

/// Whether any kernel of this build has an image for a card: with a `-Dmodels` that names no such model nothing here runs on a card or in its rounds on the host.
pub const has_images = @import("production").on_card.len > 0;

/// A card of `tests/cards/`, as `tools/cards.py` writes it.
pub const Card = struct {
    model: []const u8,
    deck: []const u8,
    deck_sha256: []const u8,
    line: []const u8,
    parameters: []const device.Parameter,
};

/// The cards the fixture names, by name.
pub const cards = .{
    .bsim4_nch = @as(Card, @import("../../cards/bsim4_nch.zon")),
    .bsim4_pch = @as(Card, @import("../../cards/bsim4_pch.zon")),
    .psp103_n = @as(Card, @import("../../cards/psp103_n.zon")),
    .psp103_p = @as(Card, @import("../../cards/psp103_p.zon")),
};

/// One circuit of the fixture, its oracle, its tolerance and ngspice's node voltages.
pub const Example = struct {
    name: []const u8,
    oracle: []const u8,
    deck: []const u8,
    deck_sha256: []const u8,
    relative: f64,
    absolute: f64,
    /// The rung of the continuation ladder ngspice's log shows it converged
    /// on: `plain`, `gmin` or `source` (cktop.c's stepping notes).
    rung: []const u8,
    /// The unknowns ngspice solves for: nodes, source branches and the
    /// devices' internal nodes after its collapse.
    unknowns: u32,
    supplies: []const struct { plus: []const u8, minus: []const u8, volts: f64 },
    resistors: []const struct { a: []const u8, b: []const u8, ohms: f64 },
    devices: []const struct { card: []const u8, terminals: []const []const u8, geometry: []const device.Parameter, mfactor: f64 },
    expected: []const struct { node: []const u8, volts: f64 },
};

/// `models.zon`, written by `generate.py`.
pub const fixture: struct {
    ngspice: []const u8,
    vera: []const u8,
    sources: []const struct { path: []const u8, sha256: []const u8 },
    circuits: []const Example,
} = @import("../models.zon");

/// The core's accuracy in the comparison: an acceptance test that sees an
/// error of a few picovolts, tighter than the oracle's own, so the
/// comparison measures the oracle.
pub const tight: core.Accuracy = .{ .reltol = 1e-10, .vntol = 1e-13, .abstol = 1e-16 };

/// The planner's view of the machine running the tests.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The distinct node names of a fixture circuit, ground ("0") left out.
const Names = struct {
    const capacity = 16;
    list: [capacity][]const u8 = undefined,
    count: u32 = 0,
    bytes: u32 = 0,

    fn add(names: *Names, more: []const []const u8) void {
        for (more) |name| {
            if (std.mem.eql(u8, name, "0") or names.index(name) != null) continue;
            std.debug.assert(names.count < capacity);
            names.list[names.count] = name;
            names.count += 1;
            names.bytes += @intCast(name.len);
        }
    }

    fn index(names: Names, name: []const u8) ?usize {
        for (names.list[0..names.count], 0..) |known, at| if (std.mem.eql(u8, known, name)) return at;
        return null;
    }

    /// The node of `name` among `nodes`, made in `list` order; ground for "0".
    fn find(names: Names, nodes: []const core.circuit.NodeId, name: []const u8) core.circuit.NodeId {
        return if (std.mem.eql(u8, name, "0")) ground else nodes[names.index(name).?];
    }
};

/// Whether model `name` has no kernel in this build.
pub fn isBare(name: []const u8) bool {
    @setEvalBranchQuota(20_000);
    for (@import("production").kernels) |kernel| if (std.mem.eql(u8, kernel.model, name)) return false;
    return true;
}

/// The fixture circuit named `name` under `oracle`.
/// Asserts that the fixture holds it.
pub fn exampleNamed(name: []const u8, oracle: []const u8) Example {
    for (fixture.circuits) |example| {
        if (std.mem.eql(u8, example.name, name) and std.mem.eql(u8, example.oracle, oracle)) return example;
    }
    unreachable;
}

/// Fails unless the core's operating point of `example`, at `tight`, is
/// ngspice's within the example's tolerance at every node it lists, the
/// core's continuation ladder converged on the rung ngspice's did, and,
/// under the OSDI oracle (whose collapse is VerA's own), the circuit has
/// ngspice's unknowns:
/// `error.LaneFailed` when the core reaches no operating point.
pub fn expectOperatingPoint(gpa: Allocator, pool: *exec.Pool, example: Example) anyerror!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try build(gpa, example);
    defer circuit.deinit();
    if (std.mem.eql(u8, example.oracle, "osdi")) try testing.expectEqual(example.unknowns, circuit.unknown_count);
    var rung: continuation.Rung = undefined;
    const result = try operatingPointOn(gpa, arena.allocator(), &circuit, tight, pool, &rung);
    testing.expectEqualStrings(example.rung, @tagName(rung)) catch |failure| {
        std.debug.print("{s} ({s}): converged on another rung than ngspice\n", .{ example.name, example.oracle });
        return failure;
    };
    for (example.expected) |node| {
        const actual = voltageOf(result, node.node);
        testing.expectApproxEqAbs(node.volts, actual, example.absolute + example.relative * @abs(node.volts)) catch |failure| {
            std.debug.print("{s} ({s}): v({s})\n", .{ example.name, example.oracle, node.node });
            return failure;
        };
    }
}

/// The circuit `example` describes: its supplies, resistors and devices,
/// each device a batch of its own card and geometry. Caller owns it.
pub fn build(gpa: Allocator, example: Example) !Circuit {
    return buildAs(gpa, example, false);
}

/// `build`, each device by its model's own evaluation, whatever kernel serves its card.
pub fn buildBare(gpa: Allocator, example: Example) !Circuit {
    return buildAs(gpa, example, true);
}

/// Runs one operating point of `circuit` through the spine on `pool` and
/// returns its result, which lives in `arena`: `error.LaneFailed` when the
/// spine reaches none.
pub fn operatingPoint(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool) !core.Result {
    var rung: continuation.Rung = undefined;
    return operatingPointOn(gpa, arena, circuit, accuracy, pool, &rung);
}

/// `operatingPoint`, and the rung of the continuation ladder it converged on, in `rung`.
/// The ladder from zero is pinned: its rung is what is compared with ngspice's.
pub fn operatingPointOn(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool, rung: *continuation.Rung) !core.Result {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 1);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        .parameters = .{ .op = &.{.{}} },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = .{ .initialiser = .continuation },
    });
    try testing.expectEqual(@as(?run.Refusal, null), report.refusals[0]);
    if (report.statuses[0] != .complete) return error.LaneFailed;
    rung.* = report.continuation[0].converged_on.?;
    return report.results[0];
}

/// The voltage of the node named `name` in an operating-point result.
/// Asserts that the result holds the node.
pub fn voltageOf(result: core.Result, name: []const u8) f64 {
    var buffer: [32]u8 = undefined;
    const label = std.fmt.bufPrint(&buffer, "v({s})", .{name}) catch unreachable;
    for (result.varnames, result.data) |varname, value| if (std.mem.eql(u8, varname, label)) return value;
    unreachable;
}

// ---- private ----

/// `build` and `buildBare`.
fn buildAs(gpa: Allocator, example: Example, bare: bool) !Circuit {
    var names: Names = .{};
    for (example.supplies) |supply| names.add(&.{ supply.plus, supply.minus });
    for (example.resistors) |resistor| names.add(&.{ resistor.a, resistor.b });
    for (example.devices) |part| names.add(part.terminals);
    var builder: Builder = try .init(gpa, .{
        .nodes = names.count,
        .name_bytes = names.bytes,
        .voltage_sources = @intCast(example.supplies.len),
        .resistors = @intCast(example.resistors.len),
        .batches = @intCast(example.devices.len),
    });
    errdefer builder.deinit();
    var nodes: [Names.capacity]core.circuit.NodeId = undefined;
    for (names.list[0..names.count], nodes[0..names.count]) |name, *id| id.* = builder.node(name);
    for (example.supplies) |supply| builder.voltageSource(names.find(&nodes, supply.plus), names.find(&nodes, supply.minus), supply.volts);
    for (example.resistors) |resistor| builder.resistor(names.find(&nodes, resistor.a), names.find(&nodes, resistor.b), resistor.ohms);
    for (example.devices) |part| {
        const card = cardNamed(part.card);
        const kind = std.meta.stringToEnum(device.Kind, card.model).?;
        const words = try device.prepare(gpa, kind, card.parameters, part.geometry);
        defer gpa.free(words);
        if (bare) device.withoutKernel(kind, words);
        const batch = try device.productionCard(&builder, kind, words, 1);
        var terminals: [4]core.circuit.NodeId = undefined;
        for (&terminals, part.terminals) |*terminal, name| terminal.* = names.find(&nodes, name);
        try batch.instance(&builder, &terminals, &.{.{ .name = "mfactor", .value = part.mfactor }});
    }
    return builder.finish();
}

/// The card `tests/cards/<name>.zon`.
fn cardNamed(name: []const u8) Card {
    inline for (@typeInfo(@TypeOf(cards)).@"struct".field_names) |field| {
        if (std.mem.eql(u8, field, name)) return @field(cards, field);
    }
    unreachable;
}
