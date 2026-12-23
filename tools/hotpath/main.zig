//! The program behind `zig build hotpath`: one circuit and one analysis in;
//! what a run of it costs the machine out, for `gate.py` to judge: per run
//! in one process whether it completed, what it asked of its allocator, how
//! often that asked the system, its page faults, the units it went through (steps, points, frequencies) and a hash
//! of its answer. `list` prints every pair the gate asks for. The circuits
//! are the bench's generators at about a hundred transistors, one per kind
//! of structure, so a pair takes well under a second; each analysis asks
//! one short row, whose length `scale=` multiplies. Built ReleaseFast with
//! the bench's machine file: the plans a caller gets, unless pinned here.
//! Cites: the owner's plan, step 0 ("a smoke run of every analysis on every
//! case"); docs/DECISIONS.md HG1 to HG4.
//!
//! Usage: `circuit-core-hotpath list`, or `circuit-core-hotpath <circuit>
//! <analysis> [workers=<n>] [repeats=<n>] [scale=<n>]
//! [memory=kept|fresh]`, kept unless asked: one `run.Memory` for all repeats, or
//! the system's allocator for each.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const bottleneck = @import("bottleneck");
const Counting = @import("counting.zig").Counting;
const Circuit = core.circuit.Circuit;

/// One circuit per kind of structure the hot paths treat differently.
const Structure = enum {
    /// 50 BSIM4 inverters in a row: tiny, thin, device-bound.
    chain,
    /// 20 BSIM4 inverters joined by RC ladders: thin, solver-heavier.
    wired,
    /// 8 rows of 6 BSIM4 inverters on supply meshes: a thick block.
    mesh,
    /// An 8 by 4 array of square-law SRAM cells.
    sram,
    /// An 11-stage free-running ring: an autonomous circuit.
    ring,
    /// A 4-bit ripple counter: digital state and events.
    ripple,
};

/// Every analysis of the registry, sensitivity and the periodic steady state in both their forms.
const Ask = enum { op, tran, dc, ac, tf, pz, sp, noise, sens, sens_ac, pss, balance, pac, pnoise, tnoise };

/// How a pair runs.
const Knobs = struct { workers: u32 = 1, repeats: u32 = 1, scale: u32 = 1, memory: enum { kept, fresh } = .kept };

/// Stages of the ring.
const ring_stages = 11;

comptime {
    // A Debug build times and allocates its own checks.
    assert(builtin.mode == .fast);
}

/// Prints the pairs, or runs one. Errors: `Usage` for an argument that
/// names nothing; the spine's.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var buffer: [1 << 12]u8 = undefined;
    var file = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const writer = &file.interface;
    if (arguments.len == 2 and std.mem.eql(u8, arguments[1], "list")) {
        for (std.enums.values(Structure)) |structure| for (std.enums.values(Ask)) |ask| {
            if (applies(structure, ask)) try writer.print("{t} {t}\n", .{ structure, ask });
        };
        return writer.flush();
    }
    if (arguments.len < 3) return error.Usage;
    const structure = std.meta.stringToEnum(Structure, arguments[1]) orelse return error.Usage;
    const ask = std.meta.stringToEnum(Ask, arguments[2]) orelse return error.Usage;
    if (!applies(structure, ask)) return error.Usage;
    var knobs: Knobs = .{};
    for (arguments[3..]) |argument| if (!set(&knobs, argument)) return error.Usage;
    if (knobs.workers == 0 or knobs.repeats == 0 or knobs.scale == 0) return error.Usage;

    var circuit = try build(init.gpa, structure);
    defer circuit.deinit();
    const session = try sessionOf(arena, &circuit, structure, ask, knobs.scale);
    var pool: exec.Pool = try .init(init.gpa, init.io, knobs.workers);
    defer pool.deinit(init.gpa);
    var system: Counting = .{ .backing = init.gpa };
    var memory: run.Memory = .init(system.allocator(), init.io);
    defer memory.deinit();
    for (0..knobs.repeats) |repeat| {
        const calls = system.calls.load(.monotonic);
        var asked: Counting = .{ .backing = if (knobs.memory == .kept) memory.allocator() else system.allocator() };
        try measure(&asked, init.io, &pool, session, repeat, writer);
        memory.settle();
        try writer.print(" system={d}\n", .{system.calls.load(.monotonic) - calls});
        try writer.flush();
    }
}

// ---- private ----

/// Whether `structure` has what `ask` needs: a two-port sweep takes two
/// sources, a small-signal transfer or a sweep one that is not the only supply.
fn applies(structure: Structure, ask: Ask) bool {
    return switch (ask) {
        .sp, .dc, .ac, .tf, .pz, .sens_ac, .pac => structure != .ring,
        .op, .tran, .noise, .sens, .pss, .balance, .pnoise => true,
        // A digital circuit is refused by name (DECISIONS TN1).
        .tnoise => structure != .ripple,
    };
}

/// The circuit of `structure`, the caller's to `deinit`.
fn build(gpa: Allocator, structure: Structure) Allocator.Error!Circuit {
    const n = cards.bsim4_nch.parameters;
    const p = cards.bsim4_pch.parameters;
    return switch (structure) {
        .chain => circuits.cmosChain(gpa, .bsim4va, .{ .stages = 50, .pulse = true, .n = n, .p = p }),
        .wired => circuits.cmosChain(gpa, .bsim4va, .{ .stages = 20, .segments = 10, .pulse = true, .n = n, .p = p }),
        .mesh => circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 8, .stages = 6, .segments = 2, .n = n, .p = p }),
        .sram => circuits.sram(gpa, .{ .rows = 8, .columns = 4 }),
        .ring => circuits.ring(gpa, .{ .stages = ring_stages }),
        .ripple => circuits.digital.ripple(gpa, .{ .flip_flops = 4 }),
    };
}

/// One query of `ask` on `circuit`, `scale` times its shortest length. The
/// input is the circuit's last source, the output its last node.
fn sessionOf(arena: Allocator, circuit: *const Circuit, structure: Structure, ask: Ask, scale: u32) Allocator.Error!run.Session {
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    const sources = circuit.voltage_sources.volts.len;
    assert(sources >= 1);
    const output: core.UnknownId = .from(circuit.nodeCount() - 1);
    const period: f64 = switch (structure) {
        .chain, .wired, .mesh, .sram => 1e-9,
        .ring => 4.4e-9,
        .ripple => circuits.digital.clock_period,
    };
    const Source = @FieldType(Row("ac"), "source");
    const input: Source = .from(sources - 1);
    const sweep: @FieldType(Row("ac"), "sweep") = .{ .scale = .linear, .points = 40 * scale, .start = 1e6, .stop = 1e9 };

    parameters.op = try arena.dupe(Row("op"), &.{.{}});
    parameters.pss = try arena.dupe(Row("pss"), &.{.{ .period = period, .steps = 40 * scale, .harmonics = 8 }});
    if (structure == .ring) parameters.pss = try arena.dupe(Row("pss"), &.{.{
        .period = period,
        .steps = 100 * scale,
        .harmonics = 8,
        .start = .{ .initial = try circuits.kicked(arena, .{ .stages = ring_stages }, circuits.supply_volts) },
        .settle = 10,
        .oscillator = .{ .entry = .from(1), .level = circuits.supply_volts / 2 },
    }});
    const name: []const u8 = switch (ask) {
        .op, .tran, .dc, .ac, .tf, .pz, .sp, .noise, .sens, .pss, .pac, .pnoise, .tnoise => @tagName(ask),
        .sens_ac => "sens",
        .balance => "pss",
    };
    switch (ask) {
        .op, .pss, .balance => {},
        .tran => parameters.tran = try arena.dupe(Row("tran"), &.{.{ .end = period * @as(f64, @floatFromInt(scale)), .print_step = period / 100 }}),
        .dc => parameters.dc = try arena.dupe(Row("dc"), &.{.{ .swept = .{ .source = .from(sources - 1) }, .start = 0, .stop = 1, .step = 1 / @as(f64, @floatFromInt(64 * scale)) }}),
        .ac => parameters.ac = try arena.dupe(Row("ac"), &.{.{ .source = input, .sweep = sweep }}),
        .tf => parameters.tf = try arena.dupe(Row("tf"), &.{.{ .output = output, .source = .from(sources - 1) }}),
        .pz => parameters.pz = try arena.dupe(Row("pz"), &.{.{ .output = output, .source = .from(sources - 1) }}),
        .sp => parameters.sp = try arena.dupe(Row("sp"), &.{.{ .ports = .{ .from(0), .from(sources - 1) }, .sweep = sweep }}),
        .noise => parameters.noise = try arena.dupe(Row("noise"), &.{.{ .output = output, .sweep = sweep }}),
        .sens => parameters.sens = try arena.dupe(Row("sens"), &.{.{ .output = output }}),
        .sens_ac => parameters.sens = try arena.dupe(Row("sens"), &.{.{ .output = output, .alternating = .{ .source = .from(sources - 1), .sweep = sweep } }}),
        .pac => parameters.pac = try arena.dupe(Row("pac"), &.{.{ .source = .from(sources - 1), .sweep = sweep }}),
        .pnoise => parameters.pnoise = try arena.dupe(Row("pnoise"), &.{.{ .output = output, .sweep = sweep }}),
        .tnoise => {
            parameters.tran = try arena.dupe(Row("tran"), &.{.{ .end = period * @as(f64, @floatFromInt(scale)), .print_step = period / 100 }});
            parameters.tnoise = try arena.dupe(Row("tnoise"), &.{.{ .output = output, .instants = try arena.dupe(f64, &.{period / 2}) }});
        },
    }
    const tag = inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| {
        if (std.mem.eql(u8, field, name)) break run.tagOf(field);
    } else unreachable;
    return .{
        .circuit = circuit,
        .queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }}),
        .parameters = parameters,
        .machine = &bottleneck.machine,
        .overrides = if (ask == .balance) .{ .steady = .harmonic_balance } else .{},
    };
}

/// The parameter row type of the analysis named `name`.
fn Row(comptime name: []const u8) type {
    return @typeInfo(@FieldType(run.Parameters, name)).pointer.child;
}

/// Sets the knob `argument` names (`<name>=<count>`); false when it names none.
fn set(knobs: *Knobs, argument: []const u8) bool {
    inline for (@typeInfo(Knobs).@"struct".field_names) |name| {
        if (std.mem.startsWith(u8, argument, name ++ "=")) {
            const value = argument[name.len + 1 ..];
            @field(knobs, name) = if (comptime std.mem.eql(u8, name, "memory"))
                std.meta.stringToEnum(@FieldType(Knobs, name), value) orelse return false
            else
                std.fmt.parseInt(u32, value, 10) catch return false;
            return true;
        }
    }
    return false;
}

/// Runs `session` once with the memory `asked` counts and writes `key=value`
/// fields. `units` is what the run went through: accepted steps, or the
/// points of its table.
fn measure(asked: *Counting, io: std.Io, pool: *exec.Pool, session: run.Session, repeat: usize, writer: *std.Io.Writer) !void {
    const gpa = asked.allocator();
    var ledger: probe.Ledger = try .init(asked.backing, pool.workerCount(), bottleneck.ledgerRows(session));
    defer ledger.deinit(asked.backing);
    var results: std.heap.ArenaAllocator = .init(gpa);
    defer results.deinit();
    const before = std.posix.getrusage(0).minflt;
    const report = try run.run(gpa, results.allocator(), io, pool, &ledger, session);
    const faults = std.posix.getrusage(0).minflt - before;
    const result = report.results[0];
    const units = if (report.steps[0].accepted > 0) report.steps[0].accepted else result.npoints;
    var hash: std.hash.Wyhash = .init(0);
    hash.update(std.mem.sliceAsBytes(result.data));
    try writer.print("run={d} status={t} units={d} allocations={d} faults={d} hash={x}", .{ repeat, report.statuses[0], units, asked.calls.load(.monotonic), faults, hash.final() });
    if (report.refusals[0]) |why| try writer.print(" refused={t}", .{why});
}
