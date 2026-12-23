//! What a partition of one circuit is judged by: a circuit description in;
//! the parts the held factor's tree cuts its unknowns into, its
//! transistors, and which of them replay woke in every pass of a run, out.
//! Needs the core with `woken.patch` on top; `judge.py` reads the two files.
//!
//! Usage: `partition-count <description> <out>` writes `<out>.txt`, a line
//!   parts <parts>
//!   row <unknown> <node of the tree> <part that owns the row> <stored entries>
//!   device <replaying element, or -1> <unknown or -1, of each terminal>...
//! and `<out>.woken`, u32 words: the elements each pass woke, then 0xffffffff.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const bottleneck = @import("bottleneck");
const description = @import("description");
const Technique = techniques.Module(.charge_flux_mna);
const Structure = solver.linear.held.Structure;

/// The step's weight `run/admission.zig` cuts the tree at (`trial_weight`).
const trial_weight = 2e12;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 3) return error.Usage;
    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    if (parsed.analysis != .tran) return error.NotATransient;
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    var session = try description.sessionOf(arena, &circuit, parsed, &bottleneck.machine);
    session.overrides = .{ .window = 1, .bypass = .budget };
    // One worker: the trace has one writer.
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, bottleneck.ledgerRows(session));
    defer ledger.deinit(gpa);

    var text: std.ArrayList(u8) = .empty;
    try parts(gpa, arena, io, &circuit, &pool, &ledger, &text);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.txt", .{arguments[2]}), .data = text.items });

    assembly.traced.trace = .empty;
    const report = try run.run(gpa, arena, io, &pool, &ledger, session);
    if (report.statuses[0] != .complete) return error.RunFailed;
    const woken = assembly.traced.trace.?.items;
    if (woken.len == 0) return error.NothingReplayed;
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.woken", .{arguments[2]}), .data = std.mem.sliceAsBytes(woken) });
    const steps = report.steps[0];
    var buffer: [256]u8 = undefined;
    try std.Io.File.stdout().writeStreamingAll(io, try std.fmt.bufPrint(&buffer, "accepted={d} rejected={d} iterations={d} evaluations={d}\n", .{ steps.accepted, steps.rejected, steps.iterations, steps.evaluations }));
}

// ---- private ----

/// Writes the tree's rows and the circuit's devices into `text`, which lives in `arena`.
fn parts(gpa: Allocator, arena: Allocator, io: std.Io, circuit: *const core.circuit.Circuit, pool: *exec.Pool, ledger: *probe.Ledger, text: *std.ArrayList(u8)) !void {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try Technique.systemOf(gpa, circuit, layout, .{ .charges = true, .reduced = true, .laying = .grouped });
    defer system.deinit();
    const pattern = if (system.reduced) |*reduced| reduced.split.pattern else system.conductance.pattern;
    var sparse: solver.linear.sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer sparse.deinit(gpa);
    var structure = try Structure.init(gpa, pattern, sparse.column_of_step) orelse return error.NoDiagonal;
    defer structure.deinit();
    try cut(gpa, circuit, layout, &system, &structure, pattern, pool, .{ .io = io, .ledger = ledger, .worker = 0, .query = .from(0) });

    const tree = &structure.tree;
    try text.print(arena, "parts {d}\n", .{tree.parts});
    for (0..tree.parts) |part| for (tree.spansOf(@intCast(part))) |span| for (span.from..span.to) |step| {
        const own = structure.unknown_of[step];
        const unknown = if (system.reduced) |*reduced| reduced.split.unknowns[own] else own;
        try text.print(arena, "row {d} {d} {d} {d}\n", .{ unknown, tree.node_of[step], part, structure.row_starts[step + 1] - structure.row_starts[step] });
    };
    var kept: assembly.Kept = try .init(gpa, circuit, layout, 1, 1);
    defer kept.deinit(gpa);
    for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| for (0..batch.instance_count) |instance| {
        const element: i64 = if (kept.replays(index)) @as(i64, kept.first[index]) + @as(i64, @intCast(instance)) else -1;
        try text.print(arena, "device {d}", .{element});
        for (0..batch.terminal_count) |terminal| {
            const entry = layout.entries[offsets.first_unknown + terminal * offsets.instance_count + instance];
            try text.print(arena, " {d}", .{if (entry == circuit.unknown_count) @as(i64, -1) else entry});
        }
        try text.append(arena, '\n');
    };
}

/// Cuts `structure` as `run/admission.heldEntries` does: by the held factor
/// of the devices linearised at zero.
fn cut(gpa: Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout, system: *const Technique.System, structure: *Structure, pattern: core.pattern.Pattern, pool: *exec.Pool, site: assembly.Site) !void {
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: Technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    const x = try gpa.alloc(f64, @as(usize, system.unknown_count) + 1);
    defer gpa.free(x);
    @memset(x, 0);
    assembly.seedLimits(circuit, layout, &stage, x, pool);
    assembly.linearize(.step_size, circuit, layout, &stage, x, pool, .w1, site);
    Technique.stampLinear(system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, .w1, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, pool, .w1, site);
    const linearised: Technique.Linearised = .{ .circuit = circuit, .layout = layout, .system = system, .stage = &stage, .planes = &planes };
    const passive = linearised.passive();
    const values = try gpa.alloc(f64, structure.slot_count);
    defer gpa.free(values);
    try passive.fill(passive.context, gpa, pool, 0, trial_weight, values);
    _ = try solver.linear.held.fit(gpa, pattern, structure, values) orelse return error.NoHeldFactor;
    assert(structure.tree.parts >= 1);
}
