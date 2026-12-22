//! The core's side of the comparison with ngspice: one circuit description
//! that `compare.py` wrote (the same description it writes the ngspice deck
//! from) in; the times of one process, its counts and its answers out, as
//! text `compare.py` reads. The circuit is built through the core's public
//! builder and run through the spine (`run.run`) on this host's machine
//! file, as the bench runs a case, so the planner chooses as it would for a
//! caller. Nothing of the core is changed or bypassed.
//!
//! Usage: `vs-driver <description> <answers> workers=<n> repeats=<n> [<plan field>=<value>...] [accuracy.<option>=<number>...]`,
//! a plan field pinned as `zig build bench` pins one (`initialiser=continuation`),
//! an option of `core.Accuracy` set by its name (`accuracy.itl1=200`).
//! The first run of the process is cold (`run_ns` lists every run in order).
//!
//! The description, one element per line, whitespace-separated, SI units:
//!   node <name>                                     (every node, in order, before any element)
//!   card <name> <model> <count> geometry <k=v>... parameters <k=v>...
//!   vdc <plus> <minus> <volts>
//!   vpulse <plus> <minus> <low> <high> <delay> <rise> <fall> <width> <period>
//!   r <a> <b> <ohms>          c <a> <b> <farads>
//!   m <card> <d> <g> <s> <b> [<parallel devices>]
//!   nodeset <node> <volts>                          (held in the operating point's first solve)
//!   op | tran <print_step> <end> | dc <source row> <start> <stop> <step>
//!   ac <source row> <per decade> <start> <stop>
//!   watch <node>...                                 (the nodes whose waveform is written)
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`
//! - `pub fn circuitOf(gpa: Allocator, arena: Allocator, text: []const u8) !Circuit`: a description's circuit alone, for research/assembly.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The most runs one process may time.
const repeats_max = 64;
/// The most rows of a session's ledger: one query and its prerequisites.
const rows_max = 8;
/// The most nodes a description may watch.
const watched_max = 64;

/// The analysis a description asks for, with its row of parameters.
const Analysis = union(enum) {
    op,
    tran: struct { print_step: f64, end: f64 },
    dc: struct { source: u32, start: f64, stop: f64, step: f64 },
    ac: struct { source: u32, per_decade: u32, start: f64, stop: f64 },
};

/// What the first pass over a description counts, to size the builder once.
const Census = struct {
    nodes: u32 = 0,
    name_bytes: u32 = 0,
    sources: u32 = 0,
    waveform_values: u32 = 0,
    resistors: u32 = 0,
    capacitors: u32 = 0,
    cards: u16 = 0,
};

/// One element of a description, its nodes as indices into the node list
/// (`ground_index` for ground).
const Element = union(enum) {
    vdc: struct { plus: u32, minus: u32, volts: f64 },
    vpulse: struct { plus: u32, minus: u32, values: [7]f64 },
    resistor: struct { a: u32, b: u32, ohms: f64 },
    capacitor: struct { a: u32, b: u32, farads: f64 },
    transistor: struct { card: u16, terminals: [4]u32, parallel: f64 },
};

/// A node the operating point's first solve holds near a value.
const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// The node index that stands for ground.
const ground_index = std.math.maxInt(u32);

/// A production card as parsed: its model, its instance count, its geometry and its parameters.
const CardLine = struct {
    kind: device.Kind,
    instances: u32,
    geometry: []const device.Parameter,
    parameters: []const device.Parameter,
};

/// A description parsed: its nodes, cards and elements, the analysis and the watched nodes.
const Parsed = struct {
    names: []const []const u8,
    cards: []const CardLine,
    elements: []const Element,
    nodesets: []const Nodeset,
    analysis: Analysis,
    watched: []const []const u8,
};

/// One process's measurement.
const Timed = struct {
    parse_ns: u64,
    build_ns: u64,
    run_ns: [repeats_max]u64,
    repeats: u32,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 5) return error.Usage;
    const workers = try std.fmt.parseInt(u32, valueOf(arguments[3], "workers=") orelse return error.Usage, 10);
    const repeats = try std.fmt.parseInt(u32, valueOf(arguments[4], "repeats=") orelse return error.Usage, 10);
    if (workers == 0 or repeats == 0 or repeats > repeats_max) return error.Usage;

    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    var timed: Timed = .{ .parse_ns = 0, .build_ns = 0, .run_ns = @splat(0), .repeats = repeats };

    // Parse: the description into plain data. Build: the circuit through the core's builder.
    const parse_start: std.Io.Timestamp = .now(io, .awake);
    const census = try count(text);
    const parsed = try parse(arena, text, census);
    const built: std.Io.Timestamp = .now(io, .awake);
    timed.parse_ns = elapsed(parse_start, built);
    var circuit = try build(gpa, parsed, census);
    defer circuit.deinit();
    timed.build_ns = elapsed(built, .now(io, .awake));
    const analysis = parsed.analysis;

    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var session = try sessionOf(arena, &circuit, analysis, parsed.nodesets);
    for (arguments[5..]) |argument| {
        if (!pin(&session.overrides, argument) and !try option(&session.accuracy, argument)) return error.Usage;
    }

    var last: ?run.Report = null;
    var regions: [probe.region_count]probe.Totals = undefined;
    // Per row of the session (the query, then the prerequisites it names): the
    // nanoseconds of every region together and the evaluations, of the first run.
    var rows: [rows_max][2]u64 = @splat(.{ 0, 0 });
    var runs_arena: std.heap.ArenaAllocator = .init(gpa);
    defer runs_arena.deinit();
    for (0..repeats) |repeat| {
        _ = runs_arena.reset(.retain_capacity);
        var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), bottleneck.ledgerRows(session));
        defer ledger.deinit(gpa);
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(gpa, runs_arena.allocator(), io, &pool, &ledger, session);
        timed.run_ns[repeat] = elapsed(started, .now(io, .awake));
        if (repeat == 0) regions = sumRegions(&ledger, bottleneck.ledgerRows(session), &rows);
        if (repeat + 1 == repeats) last = report;
    }

    var buffer: [1 << 16]u8 = undefined;
    var file = try std.Io.Dir.cwd().createFile(io, arguments[2], .{});
    defer file.close(io);
    var writer = file.writer(io, &buffer);
    try writeAnswers(&writer.interface, &circuit, timed, last.?, &regions, parsed.watched, workers);
    if (probe.enabled) for (rows[0..bottleneck.ledgerRows(session)], 0..) |row, index| {
        try writer.interface.print("ledger_row {d} {d} {d}\n", .{ index, row[0], row[1] });
    };
    try writer.interface.flush();
}

/// The circuit `text` describes, through the core's builder. The parsed
/// lines live in `arena`; caller owns the circuit.
pub fn circuitOf(gpa: Allocator, arena: Allocator, text: []const u8) !Circuit {
    const census = try count(text);
    return build(gpa, try parse(arena, text, census), census);
}

// ---- private ----

/// Pins the plan field `argument` names (`<field>=<value>`, any enum or
/// count of `plan.Overrides`, as `zig build bench` pins one); false when it names none.
fn pin(overrides: anytype, argument: []const u8) bool {
    const Overrides = @TypeOf(overrides.*);
    inline for (@typeInfo(Overrides).@"struct".field_names) |name| {
        const Value = @typeInfo(@FieldType(Overrides, name)).optional.child;
        if (Value == u32 and std.mem.startsWith(u8, argument, name ++ "=")) {
            @field(overrides, name) = std.fmt.parseInt(u32, argument[name.len + 1 ..], 10) catch return false;
            return true;
        }
        if (@typeInfo(Value) == .@"enum" and std.mem.startsWith(u8, argument, name ++ "=")) {
            @field(overrides, name) = std.meta.stringToEnum(Value, argument[name.len + 1 ..]) orelse return false;
            return true;
        }
    }
    return false;
}

/// Sets the option of `core.Accuracy` that `argument` names
/// (`accuracy.<option>=<number>`); false when it names none.
fn option(accuracy: *core.Accuracy, argument: []const u8) !bool {
    const value = valueOf(argument, "accuracy.") orelse return false;
    inline for (@typeInfo(core.Accuracy).@"struct".field_names) |name| {
        if (std.mem.startsWith(u8, value, name ++ "=")) {
            const text = value[name.len + 1 ..];
            @field(accuracy, name) = switch (@typeInfo(@FieldType(core.Accuracy, name))) {
                .float => try std.fmt.parseFloat(f64, text),
                .int => try std.fmt.parseInt(@FieldType(core.Accuracy, name), text, 10),
                else => return false,
            };
            return true;
        }
    }
    return false;
}

fn valueOf(argument: []const u8, key: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, argument, key)) argument[key.len..] else null;
}

fn elapsed(from: std.Io.Timestamp, to: std.Io.Timestamp) u64 {
    const nanoseconds = from.durationTo(to).nanoseconds;
    assert(nanoseconds >= 0);
    return @intCast(nanoseconds);
}

/// The first pass: what the builder must hold.
fn count(text: []const u8) !Census {
    var census: Census = .{};
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var line_count: u64 = 0;
    while (lines.next()) |line| : (line_count += 1) {
        assert(line_count < 1 << 32);
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next() orelse continue;
        if (eql(head, "node")) {
            census.nodes += 1;
            census.name_bytes += @intCast((fields.next() orelse return error.BadLine).len);
        } else if (eql(head, "vdc")) {
            census.sources += 1;
        } else if (eql(head, "vpulse")) {
            census.sources += 1;
            census.waveform_values += 7;
        } else if (eql(head, "r")) {
            census.resistors += 1;
        } else if (eql(head, "c")) {
            census.capacitors += 1;
        } else if (eql(head, "card")) {
            census.cards += 1;
        }
    }
    assert(census.nodes > 0);
    return census;
}

/// The second pass: every line into plain data, node names resolved to indices.
fn parse(arena: Allocator, text: []const u8, census: Census) !Parsed {
    var names: std.ArrayList([]const u8) = try .initCapacity(arena, census.nodes);
    var cards: std.ArrayList(CardLine) = try .initCapacity(arena, census.cards);
    var card_names: std.StringHashMapUnmanaged(u16) = .empty;
    var indices: std.StringHashMapUnmanaged(u32) = .empty;
    try indices.ensureTotalCapacity(arena, census.nodes);
    var elements: std.ArrayList(Element) = .empty;
    var nodesets: std.ArrayList(Nodeset) = .empty;
    var watched: std.ArrayList([]const u8) = .empty;
    var analysis: Analysis = .op;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var line_count: u64 = 0;
    while (lines.next()) |line| : (line_count += 1) {
        assert(line_count < 1 << 32);
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next() orelse continue;
        if (eql(head, "node")) {
            const name = fields.next().?;
            indices.putAssumeCapacityNoClobber(name, @intCast(names.items.len));
            names.appendAssumeCapacity(name);
        } else if (eql(head, "card")) {
            try card_names.put(arena, fields.next().?, @intCast(cards.items.len));
            cards.appendAssumeCapacity(try cardLine(arena, &fields));
        } else if (eql(head, "vdc")) {
            try elements.append(arena, .{ .vdc = .{ .plus = try node(indices, fields.next()), .minus = try node(indices, fields.next()), .volts = try number(fields.next()) } });
        } else if (eql(head, "vpulse")) {
            const plus = try node(indices, fields.next());
            const minus = try node(indices, fields.next());
            var values: [7]f64 = undefined;
            for (&values) |*value| value.* = try number(fields.next());
            try elements.append(arena, .{ .vpulse = .{ .plus = plus, .minus = minus, .values = values } });
        } else if (eql(head, "r")) {
            try elements.append(arena, .{ .resistor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .ohms = try number(fields.next()) } });
        } else if (eql(head, "c")) {
            try elements.append(arena, .{ .capacitor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .farads = try number(fields.next()) } });
        } else if (eql(head, "m")) {
            const owner = card_names.get(fields.next().?) orelse return error.UnknownCard;
            var terminals: [4]u32 = undefined;
            for (&terminals) |*terminal| terminal.* = try node(indices, fields.next());
            try elements.append(arena, .{ .transistor = .{ .card = owner, .terminals = terminals, .parallel = if (fields.next()) |field| try number(field) else 1 } });
        } else if (eql(head, "nodeset")) {
            try nodesets.append(arena, .{ .node = .from(try node(indices, fields.next())), .volts = try number(fields.next()) });
        } else if (eql(head, "op")) {
            analysis = .op;
        } else if (eql(head, "tran")) {
            analysis = .{ .tran = .{ .print_step = try number(fields.next()), .end = try number(fields.next()) } };
        } else if (eql(head, "dc")) {
            analysis = .{ .dc = .{ .source = try std.fmt.parseInt(u32, fields.next().?, 10), .start = try number(fields.next()), .stop = try number(fields.next()), .step = try number(fields.next()) } };
        } else if (eql(head, "ac")) {
            analysis = .{ .ac = .{ .source = try std.fmt.parseInt(u32, fields.next().?, 10), .per_decade = try std.fmt.parseInt(u32, fields.next().?, 10), .start = try number(fields.next()), .stop = try number(fields.next()) } };
        } else if (eql(head, "watch")) {
            while (fields.next()) |name| try watched.append(arena, name);
        } else return error.BadLine;
    }
    if (watched.items.len > watched_max) return error.TooManyWatched;
    assert(names.items.len == census.nodes);
    return .{ .names = names.items, .cards = cards.items, .elements = elements.items, .nodesets = nodesets.items, .analysis = analysis, .watched = watched.items };
}

/// A card line's fields after its name: `<model> <count> geometry k=v... parameters k=v...`.
fn cardLine(arena: Allocator, fields: *std.mem.TokenIterator(u8, .scalar)) !CardLine {
    const kind = std.meta.stringToEnum(device.Kind, fields.next().?) orelse return error.UnknownModel;
    const instances = try std.fmt.parseInt(u32, fields.next().?, 10);
    if (!eql(fields.next().?, "geometry")) return error.BadLine;
    var geometry: std.ArrayList(device.Parameter) = .empty;
    var parameters: std.ArrayList(device.Parameter) = .empty;
    var into = &geometry;
    while (fields.next()) |field| {
        if (eql(field, "parameters")) {
            into = &parameters;
            continue;
        }
        const split = std.mem.findScalar(u8, field, '=') orelse return error.BadLine;
        try into.append(arena, .{ .name = field[0..split], .value = try number(field[split + 1 ..]) });
    }
    if (parameters.items.len == 0) return error.BadLine;
    return .{ .kind = kind, .instances = instances, .geometry = geometry.items, .parameters = parameters.items };
}

/// The circuit of `parsed`, through the core's builder: what a caller of the core does.
fn build(gpa: Allocator, parsed: Parsed, census: Census) !Circuit {
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = census.nodes,
        .name_bytes = census.name_bytes,
        .voltage_sources = census.sources,
        .waveform_values = census.waveform_values,
        .resistors = census.resistors,
        .capacitors = census.capacitors,
        .batches = census.cards,
    });
    errdefer builder.deinit();
    const ids = try gpa.alloc(NodeId, parsed.names.len);
    defer gpa.free(ids);
    for (parsed.names, ids) |name, *id| id.* = builder.node(name);
    const cards = try gpa.alloc(device.ProductionCard, parsed.cards.len);
    defer gpa.free(cards);
    for (parsed.cards, cards) |line, *made| {
        const prepared = try device.prepare(gpa, line.kind, line.parameters, line.geometry);
        defer gpa.free(prepared);
        made.* = try device.productionCard(&builder, line.kind, prepared, line.instances);
    }
    for (parsed.elements) |element| switch (element) {
        .vdc => |v| builder.voltageSource(at(ids, v.plus), at(ids, v.minus), v.volts),
        .vpulse => |v| builder.voltageWaveform(at(ids, v.plus), at(ids, v.minus), .{ .pulse = .{ .low = v.values[0], .high = v.values[1], .delay = v.values[2], .rise = v.values[3], .fall = v.values[4], .width = v.values[5], .period = v.values[6] } }),
        .resistor => |r| builder.resistor(at(ids, r.a), at(ids, r.b), r.ohms),
        .capacitor => |c| builder.capacitor(at(ids, c.a), at(ids, c.b), c.farads),
        .transistor => |m| {
            var terminals: [4]NodeId = undefined;
            for (&terminals, m.terminals) |*terminal, index| terminal.* = at(ids, index);
            try cards[m.card].instance(&builder, &terminals, &.{.{ .name = "mfactor", .value = m.parallel }});
        },
    };
    return builder.finish();
}

fn at(ids: []const NodeId, index: u32) NodeId {
    return if (index == ground_index) ground else ids[index];
}

fn node(indices: std.StringHashMapUnmanaged(u32), name: ?[]const u8) !u32 {
    const wanted = name orelse return error.BadLine;
    if (eql(wanted, "0")) return ground_index;
    return indices.get(wanted) orelse error.UnknownNode;
}

fn number(field: ?[]const u8) !f64 {
    return std.fmt.parseFloat(f64, field orelse return error.BadLine);
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

/// The session of one query of `analysis` on `circuit`, as the bench asks one:
/// row 0 of the `op` table is the circuit as built with its nodesets, the start of a transient
/// and the linearisation of an AC sweep, as ngspice's own `tran` and `ac` do.
fn sessionOf(arena: Allocator, circuit: *const Circuit, analysis: Analysis, nodesets: []const Nodeset) !run.Session {
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    parameters.op = try arena.dupe(@typeInfo(@TypeOf(parameters.op)).pointer.child, &.{.{ .nodesets = nodesets }});
    const tag: u16 = switch (analysis) {
        .op => run.tagOf("op"),
        .tran => |row| tag: {
            parameters.tran = try arena.dupe(@typeInfo(@TypeOf(parameters.tran)).pointer.child, &.{.{ .end = row.end, .print_step = row.print_step }});
            break :tag run.tagOf("tran");
        },
        .dc => |row| tag: {
            parameters.dc = try arena.dupe(@typeInfo(@TypeOf(parameters.dc)).pointer.child, &.{.{ .swept = .{ .source = .from(row.source) }, .start = row.start, .stop = row.stop, .step = row.step }});
            break :tag run.tagOf("dc");
        },
        .ac => |row| tag: {
            parameters.ac = try arena.dupe(@typeInfo(@TypeOf(parameters.ac)).pointer.child, &.{.{ .source = .from(row.source), .sweep = .{ .scale = .decade, .points = row.per_decade, .start = row.start, .stop = row.stop } }});
            break :tag run.tagOf("ac");
        },
    };
    const queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }});
    return .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &bottleneck.machine };
}

/// Every region's calls, items and nanoseconds over every row of the ledger,
/// and per row its nanoseconds and its evaluations (`per_row`).
fn sumRegions(ledger: *probe.Ledger, rows: u32, per_row: *[rows_max][2]u64) [probe.region_count]probe.Totals {
    assert(rows <= rows_max);
    var sums: [probe.region_count]probe.Totals = @splat(.{});
    for (0..rows) |row| for (std.enums.values(probe.Region), &sums) |region, *sum| {
        const totals = ledger.totals(.from(row), region);
        sum.calls += totals.calls;
        sum.items += totals.items;
        sum.nanoseconds += totals.nanoseconds;
        per_row[row][0] += totals.nanoseconds;
        if (region == .evaluate) per_row[row][1] += totals.items;
    };
    return sums;
}

fn writeAnswers(
    writer: *std.Io.Writer,
    circuit: *const Circuit,
    timed: Timed,
    report: run.Report,
    regions: *const [probe.region_count]probe.Totals,
    watched: []const []const u8,
    workers: u32,
) !void {
    try writer.print("workers {d}\nprobe {}\nunknowns {d}\nparse_ns {d}\nbuild_ns {d}\nrun_ns", .{ workers, probe.enabled, circuit.unknown_count, timed.parse_ns, timed.build_ns });
    for (timed.run_ns[0..timed.repeats]) |nanoseconds| try writer.print(" {d}", .{nanoseconds});
    try writer.print("\nstatus {t}\n", .{report.statuses[0]});
    try writer.print("iterations", .{});
    for (report.iterations) |iterations| try writer.print(" {d}", .{iterations});
    const steps = report.steps[0];
    try writer.print("\nsteps accepted {d} rejected {d} iterations {d} factors {d} rounds {d} moves {d}\n", .{ steps.accepted, steps.rejected, steps.iterations, steps.factors, steps.rounds, steps.moves });
    for (report.continuation) |record| {
        try writer.print("continuation {?t}", .{record.converged_on});
        for (std.enums.values(@TypeOf(record.iterations).Key)) |rung| try writer.print(" {t}={d}", .{ rung, record.iterations.get(rung) });
        try writer.print("\n", .{});
    }
    if (probe.enabled) for (std.enums.values(probe.Region), regions) |region, totals| {
        try writer.print("region {t} {d} {d} {d}\n", .{ region, totals.calls, totals.items, totals.nanoseconds });
    };
    try report.evaluations.print(writer, "");
    try writer.print("plan\n", .{});
    try report.plans[0].?.print(writer);
    const result = report.results[0];
    const parts: usize = if (result.is_complex) 2 else 1;
    const stride = result.varnames.len * parts;
    try writer.print("result points {d} complex {}\n", .{ result.npoints, result.is_complex });
    // An operating point writes every column; a sweep its scale and the watched nodes.
    var buffer: [watched_max + 1]usize = undefined;
    var columns: std.ArrayList(usize) = .initBuffer(&buffer);
    if (watched.len == 0 or result.varnames.len == circuit.unknown_count) {
        for (0..result.varnames.len) |index| if (index < buffer.len) columns.appendAssumeCapacity(index);
        if (result.varnames.len > buffer.len) {
            // Too many to list one by one: every column, in order.
            try writer.print("columns all", .{});
            for (result.varnames) |name| try writer.print(" {s}", .{name});
            try writer.print("\n", .{});
            for (0..result.npoints) |point| {
                try writer.print("row", .{});
                for (result.data[point * stride ..][0..stride]) |value| try writer.print(" {e}", .{value});
                try writer.print("\n", .{});
            }
            return;
        }
    } else {
        columns.appendAssumeCapacity(0);
        for (watched) |name| {
            var wanted: [80]u8 = undefined;
            const label = try std.fmt.bufPrint(&wanted, "v({s})", .{name});
            for (result.varnames, 0..) |varname, index| {
                if (std.mem.eql(u8, varname, label)) break columns.appendAssumeCapacity(index);
            } else return error.UnknownWatched;
        }
    }
    try writer.print("columns", .{});
    for (columns.items) |index| try writer.print(" {s}", .{result.varnames[index]});
    try writer.print("\n", .{});
    for (0..result.npoints) |point| {
        const row = result.data[point * stride ..][0..stride];
        try writer.print("row", .{});
        for (columns.items) |index| for (row[index * parts ..][0..parts]) |value| try writer.print(" {e}", .{value});
        try writer.print("\n", .{});
    }
    assert(columns.items.len >= 1);
}
