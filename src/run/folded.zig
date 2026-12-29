//! A session on a circuit with equal parts, run on the circuit that has each of them once: the session in; the smaller one out, and what it gives spread over
//! every node and element of the whole circuit. Decided before the run from the circuit and what is asked, never from a state. An element of the small circuit
//! is as many as it stands for, so each of its nodes has the equation of the nodes it stands for times their number, and its solution is theirs.
//! Not folded: a session of operating points alone, whose run costs little more than the look; one that asks for a thing of which one of many is another (a parameter
//! moved in one device, a pole of the parts against each other); and a circuit of which under a third would go.
//! Cites: `symmetry.zig`; docs/DECISIONS.md FO1.
//!
//! Contents:
//! - `pub const Folded = struct`
//!     - `pub fn init(gpa: Allocator, arena: Allocator, session: Session) Allocator.Error!?Folded`
//!     - `pub fn deinit(folded: *Folded) void`
//!     - `pub fn spreadRows(folded: *const Folded, arena: Allocator, comptime analysis: []const u8, asked: anytype, rows: []const f64) Allocator.Error![]const f64`
//!     - `pub fn unknownOf(folded: *const Folded, small: core.UnknownId) core.UnknownId`
//! - `pub const Sizes = struct`: how many elements a circuit had, and how many were run.
//! - `pub fn look(gpa: Allocator, arena: Allocator, io: std.Io, ledger: ?*probe.Ledger, session: Session) Allocator.Error!?Folded`
//! - `pub fn isPlain(outcomes: []const sched.Status, records: []const Record) bool`
//! - `pub fn asTold(folded: ?Folded, unknown: ?UnknownId) ?UnknownId`
//! - `pub fn rowsAsTold(folded: ?Folded, arena: Allocator, comptime analysis: []const u8, asked: anytype, rows: []const f64) Allocator.Error![]const f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const operating_point = @import("operating_point");
const assembly = @import("assembly");
const analyses = @import("analyses");
const exec = @import("exec");
const probe = @import("probe");
const sched = @import("sched");
const Record = @import("solver").nonlinear.continuation.Record;
const noise_sources = @import("small_signal").noise_sources;
const plan = @import("plan");
const features = @import("features.zig");
const parting = @import("parting.zig");
const symmetry = @import("symmetry.zig");
const Session = @import("root.zig").Session;
const Parameters = @import("parameters.zig").Parameters;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const UnknownId = core.UnknownId;
const SourceId = operating_point.SourceId;
const Quotient = core.quotient.Quotient;
const mix = symmetry.mix;
const testing = std.testing;

/// How many elements a circuit had, and how many of them were run.
pub const Sizes = struct { whole: u32, small: u32 };

/// The smaller session and the way back. Borrows the whole one, which must outlive it.
pub const Folded = struct {
    whole: *const Circuit,
    quotient: *Quotient,
    session: Session,
    sizes: Sizes,

    /// The session on the folded circuit, or null where it runs whole. What it asks lives in `arena`. Caller must `deinit` it. Errors: `OutOfMemory`.
    pub fn init(gpa: Allocator, arena: Allocator, session: Session) Allocator.Error!?Folded {
        const whole = session.circuit;
        const count = core.quotient.elementCount(whole);
        if (!isAsked(session)) return null;
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const memory = scratch.allocator();
        const colours: Marks = .{ .circuit = whole, .nodes = try memory.alloc(u64, whole.nodeCount()), .elements = try memory.alloc(u64, count) };
        @memset(colours.nodes, 0);
        @memset(colours.elements, 0);
        const multipliers = try memory.alloc(u8, whole.batches.len);
        colours.multiplied(multipliers);
        colours.ofSession(session.parameters);
        const most = count - count / 3;
        const stands = try symmetry.of(memory, whole, .{ .nodes = colours.nodes, .elements = colours.elements, .sums = session.shows_currents }, most) orelse return null;

        // A period is asked whether its equal parts stay together (DECISIONS P25).
        const alike = if (session.parameters.pss.len > 0) try memory.dupe(u32, stands) else &.{};
        // What is no multiple of itself stays as often as it was, side by side between the nodes that are now one.
        var first: u32 = count;
        for (whole.batches) |batch| first -= batch.instance_count;
        for (whole.batches, multipliers) |batch, field| {
            if (field == alone) for (stands[first..][0..batch.instance_count], 0..) |*stand, instance| {
                stand.* = @intCast(instance);
            };
            first += batch.instance_count;
        }

        // The first node of a class gives it its number.
        const node_of = try memory.alloc(NodeId, whole.nodeCount());
        var nodes: u32 = 0;
        for (node_of, stands[count..], 0..) |*node, stand, own| {
            node.* = if (stand == own) .from(nodes) else node_of[stand];
            nodes += @intFromBool(stand == own);
        }
        const quotient = try arena.create(Quotient);
        quotient.* = try .init(gpa, whole, .{ .node_of = node_of, .node_count = nodes, .stands = stands[0..count], .multipliers = multipliers });
        errdefer quotient.deinit();
        const left = core.quotient.elementCount(&quotient.circuit);
        if (left > most) {
            quotient.deinit();
            return null;
        }
        if (alike.len > 0) quotient.circuit.copies.?.parting = try parting.of(gpa, quotient.circuit.arena.allocator(), whole, alike, quotient.unknown_of);
        var small = session;
        small.circuit = &quotient.circuit;
        // Another run of the deck may fold otherwise, or not at all, and what is kept would borrow a circuit that ends with this run.
        small.keep = null;
        small.beside = null;
        inline for (.{ "op", "dc", "tran", "ac", "tf", "sp", "noise", "pss", "pac", "pnoise" }) |name| @field(small.parameters, name) = try mapped(arena, whole, quotient, @field(session.parameters, name));
        // A large circuit replays, and its points are then those after Newton's last update. The small one that stands for it gives those too: the ones before it are twice as far off.
        if (replays(session)) for (@constCast(small.parameters.tran)) |*row| {
            row.published = row.published orelse .updated;
        };
        return .{ .whole = whole, .quotient = quotient, .session = small, .sizes = .{ .whole = count, .small = left } };
    }

    /// Frees the small circuit.
    pub fn deinit(folded: *Folded) void {
        folded.quotient.deinit();
        folded.* = undefined;
    }

    /// The `rows` that `analysis` left of the small circuit for its row `asked`, as the whole one's: an unknown has the value of what stands for it, and a source its own share of
    /// their current. What is no table of the unknowns stays as it is.
    pub fn spreadRows(folded: *const Folded, arena: Allocator, comptime analysis: []const u8, asked: anytype, rows: []const f64) Allocator.Error![]const f64 {
        if (comptime std.mem.eql(u8, analysis, "noise")) return if (asked.contributions) folded.spreadShares(arena, analyses.Module(.noise), analyses.Module(.noise).leading_columns, rows) else rows;
        if (comptime std.mem.eql(u8, analysis, "pnoise")) return folded.spreadShares(arena, analyses.Module(.pnoise), 2, rows);
        if (comptime std.mem.eql(u8, analysis, "tran")) if (asked.kept.len > 0) return folded.sharedRows(arena, asked.kept, rows);
        // A row begins with its time, voltage or frequency, but an operating point's; a phasor is two numbers.
        const leading = if (comptime std.mem.eql(u8, analysis, "op")) 0 else if (comptime isOneOf(analysis, &.{ "tran", "dc", "ac", "pss", "pac" })) 1 else return rows;
        const parts = if (comptime isOneOf(analysis, &.{ "ac", "pac" })) 2 else 1;
        const quotient = folded.quotient;
        const small: usize = quotient.circuit.unknown_count;
        const stride = parts * (leading + small);
        const unknown_of = quotient.unknown_of[0 .. quotient.unknown_of.len - 1];
        assert(rows.len % stride == 0);
        const own = try arena.alloc(f64, stride);
        const out = try arena.alloc(f64, rows.len / stride * parts * (leading + unknown_of.len));
        const sources = quotient.circuit.voltage_sources;
        for (0..rows.len / stride) |row| {
            @memcpy(own, rows[row * stride ..][0..stride]);
            if (sources.first_branch != .none) for (quotient.copies, sources.first_branch.index()..) |copies, branch| for (own[parts * (leading + branch) ..][0..parts]) |*value| {
                value.* = folded.shareOf(value.*, copies);
            };
            const into = out[row * parts * (leading + unknown_of.len) ..][0 .. parts * (leading + unknown_of.len)];
            @memcpy(into[0 .. parts * leading], own[0 .. parts * leading]);
            const values = own[parts * leading ..];
            for (unknown_of, 0..) |of, unknown| into[parts * (leading + unknown) ..][0..parts].* = values[parts * of ..][0..parts].*;
        }
        return out;
    }

    /// The `rows` of a transient that holds `kept` alone, unknowns of the whole circuit: each has the column of what stands for it already, and a source its own share of the current.
    fn sharedRows(folded: *const Folded, arena: Allocator, kept: []const UnknownId, rows: []const f64) Allocator.Error![]const f64 {
        const quotient = folded.quotient;
        const sources = quotient.circuit.voltage_sources;
        const out = try arena.dupe(f64, rows);
        assert(rows.len % (kept.len + 1) == 0);
        if (sources.first_branch != .none) for (kept, 1..) |unknown, column| {
            assert(unknown != .none); // ground has no column, and its place here is past the last unknown
            const own = quotient.unknown_of[unknown.index()];
            const first = sources.first_branch.index();
            if (own < first or own >= first + quotient.copies.len) continue;
            var at = column;
            while (at < out.len) : (at += kept.len + 1) out[at] = folded.shareOf(out[at], quotient.copies[own - first]);
        };
        return out;
    }

    /// What one of `copies` equal sources carries of `current`. Of sources that were one whatever hung on them nobody knows whose is how much of it.
    fn shareOf(folded: *const Folded, current: f64, copies: u32) f64 {
        return if (copies == 1 or folded.session.shows_currents) current / @as(f64, @floatFromInt(copies)) else std.math.nan(f64);
    }

    /// The rows of the noise analysis `A`, `leading` columns and then a power for each source as `noise_sources` lists them, with a column for each of the whole
    /// circuit's: what every one of a class adds is an equal part of what the class does, for the output hears them alike. A resistor between two nodes that are
    /// one is heard at both ends alike, so not at all.
    fn spreadShares(folded: *const Folded, arena: Allocator, comptime A: type, leading: usize, rows: []const f64) Allocator.Error![]const f64 {
        const whole = folded.whole;
        const small = &folded.quotient.circuit;
        const column_of = try arena.alloc(u32, noise_sources.count(whole, A.carried_noise));
        const many = try arena.alloc(f64, noise_sources.count(small, A.carried_noise));
        @memset(many, 0);
        var next: usize = 0;
        var first: u32 = 0;
        for (whole.parts, small.parts) |part, own| {
            const record = device.layoutOf(device.kindOf(whole.batches[part.batch]));
            for (record.generators[0..record.generator_count]) |generator| if (A.carried_noise.holds(generator.kind)) {
                for (folded.quotient.instance_of[part.batch][part.first..][0..part.count]) |instance| {
                    column_of[next] = first + instance - own.first;
                    next += 1;
                }
                first += own.count;
            };
        }
        for (folded.quotient.resistor_of, column_of[next..]) |resistor, *column| column.* = if (resistor == Quotient.none) Quotient.none else first + resistor;
        for (column_of) |column| if (column != Quotient.none) {
            many[column] += 1;
        };
        const stride = leading + many.len;
        assert(rows.len % stride == 0);
        const out = try arena.alloc(f64, rows.len / stride * (leading + column_of.len));
        for (0..rows.len / stride) |row| {
            const own = rows[row * stride ..][0..stride];
            const into = out[row * (leading + column_of.len) ..][0 .. leading + column_of.len];
            @memcpy(into[0..leading], own[0..leading]);
            for (into[leading..], column_of) |*value, column| value.* = if (column == Quotient.none) 0 else own[leading + column] / many[column];
        }
        return out;
    }

    /// The first unknown of the whole circuit that `small` stands for.
    pub fn unknownOf(folded: *const Folded, small: UnknownId) UnknownId {
        return .from(std.mem.findScalar(u32, folded.quotient.unknown_of, small.index()).?);
    }
};

/// With fewer devices the smaller circuit's own start, or the look, costs what it saves: a mesh of resistors alone is run by one held factor.
const devices_min = 50;

/// In place of an instance field: this model has no multiplier that makes one instance of many.
const alone = std.math.maxInt(u8);

/// What tells nodes and elements apart beside the wiring, as it is gathered from what is asked.
const Marks = struct {
    circuit: *const Circuit,
    nodes: []u64,
    elements: []u64,

    /// Writes per batch its instance field that says how many devices an instance is, or `alone`. Of the last those with a current unknown of their own are like
    /// no other: two ideal coils side by side say one thing twice.
    fn multiplied(marks: Marks, fields: []u8) void {
        var first = marks.elements.len;
        for (marks.circuit.batches) |batch| first -= batch.instance_count;
        for (marks.circuit.batches, fields) |batch, *field| {
            field.* = multiplierOf(device.kindOf(batch)) orelse alone;
            const flows = device.layoutOf(device.kindOf(batch)).flows;
            const has_current = for (0..batch.internal_count) |internal| {
                if (flows >> @intCast(batch.terminal_count + internal) & 1 == 1 and batch.ownsInternal(@intCast(internal))) break true;
            } else false;
            if (field.* == alone and has_current) {
                for (marks.elements[first..][0..batch.instance_count], 0..) |*colour, instance| colour.* = unlike(instance);
            }
            first += batch.instance_count;
        }
    }

    /// Marks what the rows of every analysis name: a node or a source that something is asked of is like no other, and nodes that begin or are held at
    /// different volts are unlike.
    fn ofSession(marks: Marks, parameters: Parameters) void {
        for (parameters.op) |row| {
            marks.source(row.source);
            for (row.nodesets) |one| marks.valued(one.node, one.volts, 1);
            for (row.held) |one| marks.valued(one.node, one.volts, 2);
        }
        for (parameters.dc) |row| {
            marks.source(row.swept.source);
            for (row.nodesets) |one| marks.valued(one.node, one.volts, 1);
        }
        for (parameters.tran) |row| {
            marks.source(row.source);
            for (row.crossings) |one| {
                marks.valued(one.node, one.threshold, 3);
                marks.valued(one.node, one.band, 4);
            }
            if (row.start == .initial) marks.begun(row.start.initial);
        }
        for (parameters.pss) |row| {
            marks.source(row.source);
            // The node that says when a period begins is no other's equal: it was pushed, and its like may stand still or swing at another time.
            if (row.oscillator) |phase| marks.unknown(phase.entry.index(), unlike(phase.entry.index()));
            if (row.start == .initial) marks.begun(row.start.initial);
        }
        for (parameters.ac) |row| marks.source(row.source);
        for (parameters.pac) |row| marks.source(row.source);
        for (parameters.tf) |row| {
            marks.source(row.source);
            for ([_]UnknownId{ row.output, row.against }) |one| if (one != .none) marks.unknown(one.index(), unlike(one.index()));
            if (row.drive) |drive| for ([_]NodeId{ drive.from, drive.into }) |node| if (node != .none) marks.unknown(node.index(), unlike(node.index()));
        }
        for (parameters.sp) |row| for (row.ports) |port| marks.source(port);
        for (parameters.noise) |row| {
            marks.source(row.source);
            for ([_]UnknownId{ row.output, row.against }) |one| if (one != .none) marks.unknown(one.index(), unlike(one.index()));
        }
        for (parameters.pnoise) |row| for ([_]UnknownId{ row.output, row.against }) |one| if (one != .none) marks.unknown(one.index(), unlike(one.index()));
    }

    fn source(marks: Marks, row: SourceId) void {
        if (row != .none) marks.elements[row.index()] = unlike(row.index());
    }

    /// What every unknown begins at.
    fn begun(marks: Marks, values: []const f64) void {
        for (values, 0..) |value, at| if (value != 0) marks.unknown(@intCast(at), mix(@as(u64, @bitCast(value)) +% 5));
    }

    fn valued(marks: Marks, node: NodeId, value: f64, what: u64) void {
        marks.nodes[node.index()] = mix(marks.nodes[node.index()] +% mix(@as(u64, @bitCast(value)) +% what));
    }

    /// Adds `colour` to a node, or to the element whose current or inner node `row` is.
    fn unknown(marks: Marks, row: u32, colour: u64) void {
        const circuit = marks.circuit;
        const of = if (row < marks.nodes.len) &marks.nodes[row] else of: {
            var element = row - marks.nodes.len;
            if (element < circuit.voltage_sources.volts.len) break :of &marks.elements[element];
            element = marks.elements.len;
            for (circuit.batches) |batch| element -= batch.instance_count;
            for (circuit.batches) |batch| {
                for (batch.parts) |part| for (0..batch.internal_count) |internal| if (batch.ownsInternal(@intCast(internal)) and part.count > 0) {
                    const first = batch.internal(@intCast(internal), part.first).index();
                    if (row >= first and row - first < part.count) break :of &marks.elements[element + part.first + row - first];
                };
                element += batch.instance_count;
            } else unreachable;
        };
        of.* = mix(of.* +% colour);
    }
};

/// The folded session of one that asks to be (`Session.folds`), looked for in a `symbolic` region with an item an element; null where it runs as it is.
/// Caller must `deinit` it. Errors: `OutOfMemory`.
pub fn look(gpa: Allocator, arena: Allocator, io: std.Io, ledger: ?*probe.Ledger, session: Session) Allocator.Error!?Folded {
    if (!session.folds) return null;
    const looked = probe.begin(io, ledger);
    const folded: ?Folded = try .init(gpa, arena, session);
    probe.end(looked, io, ledger, 0, .from(0), .symbolic, core.quotient.elementCount(session.circuit));
    return folded;
}

/// Whether every query of a folded circuit came to its end, at a point with no cell between two states and no node that strayed.
pub fn isPlain(outcomes: []const sched.Status, records: []const Record) bool {
    return for (outcomes, records) |outcome, record| {
        if (outcome != .complete or record.undecided.cells > 0 or record.stray != null) break false;
    } else true;
}

/// An unknown of the circuit that was run, or `.none`, as the one it was told as has it.
pub fn asTold(folded: ?Folded, unknown: ?UnknownId) ?UnknownId {
    const found = unknown orelse return null;
    return if (folded) |*one| (if (found == .none) found else one.unknownOf(found)) else found;
}

/// The `rows` that `analysis` left, as the circuit that was told has them: `Folded.spreadRows`, or themselves.
pub fn rowsAsTold(folded: ?Folded, arena: Allocator, comptime analysis: []const u8, asked: anytype, rows: []const f64) Allocator.Error![]const f64 {
    return if (folded) |*one| one.spreadRows(arena, analysis, asked, rows) else rows;
}

// ---- private ----

/// The instance field of `kind` by which one instance is as many devices side by side, or null: a hand-written model has none, and three read it in their own
/// equations. ngspice's diode leaks its `gmin` once, however many it is, and heats one resistance; two resistors draw their mismatch by it.
fn multiplierOf(kind: device.Kind) ?u8 {
    const record = device.layoutOf(kind);
    for ([_][]const u8{ "diode", "r2_cmc", "r3_cmc" }) |own| if (std.mem.eql(u8, @tagName(device.modelOfKernel(kind)), own)) return null;
    return for (record.field_names[0..record.field_count], 0..) |name, index| {
        if (std.mem.eql(u8, std.mem.span(name), "mfactor")) break @intCast(index);
    } else null;
}

/// A colour that no other row has.
fn unlike(row: usize) u64 {
    return mix(1 << 40 | @as(u64, row)) | 1;
}

fn isOneOf(name: []const u8, list: []const []const u8) bool {
    return for (list) |one| {
        if (std.mem.eql(u8, one, name)) break true;
    } else false;
}

/// Whether every query is one that equal parts answer alike, and one of them is worth the look.
fn isAsked(session: Session) bool {
    var devices: u32 = 0;
    for (session.circuit.batches) |batch| devices += if (batch.plane == .iteration) batch.instance_count else 0;
    if (devices < devices_min) return false;
    var moves = false;
    for (session.queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        .op => {},
        .dc, .tran, .ac, .tf, .sp, .noise, .pss, .pac, .pnoise => moves = true,
        else => return false,
    };
    // The points of a run made for those that start at them are of the circuit as it is.
    if (session.keep) |kept| if (kept.wants_points) return false;
    // Nobody has held a folded run on a card against the processor's (`copies` in `window/card/tables.zig`).
    if ((session.overrides.evaluate orelse .cpu) != .cpu) return false;
    // One device's own field is another than its like's; so is a resistor that makes no noise.
    for (session.parameters.op) |row| if (row.field != null) return false;
    for (session.parameters.dc) |row| if (row.swept == .field) return false;
    for (session.parameters.noise) |row| if (row.silent.len != 0) return false;
    return moves;
}

/// Whether the transients of `session` would replay on a budget with its whole circuit (`plan.Item.replay_budget`).
fn replays(session: Session) bool {
    for (session.parameters.tran) |row| if (features.replayBarOf(row) != .none) return false;
    var instances: u64 = 0;
    for (session.circuit.batches) |batch| instances += if (assembly.canReplay(batch)) batch.instance_count else 0;
    return instances >= plan.replay_instances_min;
}

/// Whether a value of `V` can name a node, an unknown or a source.
fn names(comptime V: type) bool {
    return V == UnknownId or V == NodeId or V == SourceId or switch (@typeInfo(V)) {
        .pointer => |pointer| names(pointer.child),
        .optional => |optional| names(optional.child),
        .array => |array| names(array.child),
        .@"struct" => |of| for (of.field_types) |Field| {
            if (names(Field)) break true;
        } else false,
        .@"union" => |of| for (of.field_types) |Field| {
            if (names(Field) or Field == []const f64) break true;
        } else false,
        else => false,
    };
}

/// `value`, a row of parameters or a part of one, with every node, unknown and source of `whole` as the small circuit has it. The volts a transient is given
/// to begin at, the one plane of all unknowns, are those of the first of each class.
fn mapped(arena: Allocator, whole: *const Circuit, quotient: *const Quotient, value: anytype) Allocator.Error!@TypeOf(value) {
    const V = @TypeOf(value);
    if (comptime !names(V)) return value;
    if (V == UnknownId or V == NodeId or V == SourceId) {
        if (value == .none) return value;
        if (V != SourceId) return .from(quotient.unknown_of[value.index()]);
        return .from(quotient.unknown_of[whole.voltage_sources.first_branch.index() + value.index()] - quotient.circuit.voltage_sources.first_branch.index());
    }
    switch (@typeInfo(V)) {
        .pointer => |pointer| {
            const out = try arena.alloc(pointer.child, value.len);
            for (out, value) |*to, from| to.* = try mapped(arena, whole, quotient, from);
            return out;
        },
        .optional => return if (value) |given| try mapped(arena, whole, quotient, given) else null,
        .array => {
            var out = value;
            for (&out, value) |*to, from| to.* = try mapped(arena, whole, quotient, from);
            return out;
        },
        .@"struct" => |of| {
            var out = value;
            inline for (of.field_names) |name| @field(out, name) = try mapped(arena, whole, quotient, @field(value, name));
            return out;
        },
        .@"union" => switch (value) {
            inline else => |given, tag| {
                if (@TypeOf(given) != []const f64) return @unionInit(V, @tagName(tag), try mapped(arena, whole, quotient, given));
                const out = try arena.alloc(f64, quotient.circuit.unknown_count);
                var at = given.len;
                while (at > 0) {
                    at -= 1;
                    if (quotient.unknown_of[at] < out.len) out[quotient.unknown_of[at]] = given[at];
                }
                return @unionInit(V, @tagName(tag), out);
            },
        },
        else => comptime unreachable,
    }
}

// ---- tests ----

test "every model but those named is as many devices as its multiplier says" {
    // Oracle: the definition of parallel devices: what goes into a node, its slopes, its charge and the power of its noise are three times one device's. An equation of the model's own is too, which says the same as one of it.
    // Each model of the build on the card it has for tests, at two drawn points; those named fail it on some card, `diode` on this one.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var seen: u32 = 0;
    for (std.enums.values(device.Kind)) |kind| {
        const is_diode = std.mem.eql(u8, @tagName(kind), "diode");
        if (multiplierOf(kind) == null and !is_diode) continue;
        const words = try device.example(gpa, kind);
        defer gpa.free(words);
        var circuit = built: {
            var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 64, .batches = 1 });
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, device.modelOfKernel(kind), words, 2);
            var nodes: [64]NodeId = undefined;
            const terminals = nodes[0..device.layoutOf(device.modelOfKernel(kind)).terminal_count];
            for (terminals) |*node| node.* = builder.node("");
            batch.tie(terminals);
            for ([_]f64{ 1, 3 }) |m| try batch.instance(&builder, terminals, &.{.{ .name = "mfactor", .value = m }});
            break :built try builder.finish();
        };
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 2, .none);
        defer stage.deinit(gpa);
        const x = try gpa.alloc(f64, 2 * @as(usize, layout.entry_count));
        defer gpa.free(x);
        // The inner unknowns of the two instances are at the same volts.
        const placed = circuit.batches[0];
        for (x, 0..) |*volts, at| volts.* = if (at / 2 == circuit.unknown_count) 0 else @as(f64, @floatFromInt(mix(at) % 1000)) / 1000;
        for (0..placed.internal_count) |internal| if (placed.ownsInternal(@intCast(internal))) for (0..2) |lane| {
            x[2 * placed.internal(@intCast(internal), 1).index() + lane] = x[2 * placed.internal(@intCast(internal), 0).index() + lane];
        };
        const site: assembly.Site = .{ .io = testing.io, .ledger = null, .worker = 0, .query = .from(0) };
        assembly.seedLimits(&circuit, layout, &stage, x, &pool);
        for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| assembly.linearize(plane, &circuit, layout, &stage, x, &pool, .w1, site);
        var holds = true;
        for (0..layout.staged[0].outputs.len) |number| for (0..2) |lane| {
            const cell = 2 * @as(usize, layout.cell(.from(0), @intCast(number), 0)) + lane;
            const one, const three = .{ stage.cells[cell], stage.cells[cell + 2] };
            if (@abs(three - 3 * one) > 1e-12 * @abs(3 * one)) holds = false;
        };
        // And its noise, whose powers add.
        var sources: noise_sources.Sources = try .init(gpa, &circuit, layout, 2, .white_and_flicker);
        defer sources.deinit(gpa);
        const remembered = try gpa.alloc(f64, 2 * @as(usize, layout.state_count));
        defer gpa.free(remembered);
        @memset(remembered, 0);
        sources.evaluate(&circuit, layout, x, remembered, &pool);
        for (0..sources.count / 2) |source| for (0..2) |point| {
            const one, const three = .{ sources.density[4 * source + point], sources.density[4 * source + 2 + point] };
            if (@abs(three - 3 * one) > 1e-12 * @abs(3 * one)) holds = false;
        };
        errdefer std.debug.print("{t}\n", .{kind});
        try testing.expectEqual(!is_diode, holds);
        seen += 1;
    }
    try testing.expect(seen >= 8);
}
