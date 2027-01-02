//! What a run leaves for runs beside it: a session in; out what of its work hangs on the shape of its circuit alone, and
//! where its operating points stand. Another session on a circuit of that shape, whose elements and cards have other
//! values, then builds no pattern, no order and no table, and may start from those points. A run beside reads this and
//! nothing of another one, so its bytes hang on the run that kept it and on itself, whatever runs at the same time.
//! Cites: docs/DECISIONS.md KR14; docs/research/verdicts/05b-ensembles-and-mixed-signal.md, `run-beside`.
//!
//! Contents:
//! - `pub const Kept = struct`: what one run left.
//!     - `pub fn deinit(kept: *Kept) void`
//!     - `pub fn serves(kept: *const Kept) bool`
//!     - `pub fn holds(kept: *const Kept, session: Session) bool`
//!     - `pub fn take(kept: *Kept, session: Session, points: []const f64, alone: []const bool, is_singular: bool) Allocator.Error!void`
//!     - `pub fn topologyOf(kept: *const Kept, memory: Allocator, circuit: *const Circuit) Allocator.Error!Topology`
//!     - `pub fn instead(session: Session) ?Session`
//! - `pub const Beside = struct`: what a run beside another takes from it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const technique = @import("technique");
const admission = @import("admission.zig");
const Session = @import("root.zig").Session;
const Topology = @import("topology.zig").Topology;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// What one run left (`Session.keep`). It borrows that run's session and circuit, which must outlive it, and stays where it
/// is: parts of the topology point into it. Any number of runs may read it at once.
pub const Kept = struct {
    /// Everything it holds is of this one, which the run's own scratch is not.
    gpa: Allocator,
    /// Whether the run is made for its operating points alone, where runs beside will start: it solves nothing else, and looks
    /// once whether each is the only one its circuit has.
    wants_points: bool = false,
    session: ?Session = null,
    topology: ?Topology = null,
    /// The unknowns of every row of the schedule, as `Outcome.values`; not a number for a row where nobody may start. Empty
    /// where they are not wanted, and where a device remembers a position, which its volts do not tell.
    points: []f64 = &.{},
    /// The same for every row, whatever other state its circuit may have: for a run whose values are so near that it stays in this one.
    rests: []f64 = &.{},

    /// Frees what the run left. No run beside may read it any more.
    pub fn deinit(kept: *Kept) void {
        if (kept.topology) |*topology| topology.deinit(kept.gpa);
        kept.gpa.free(kept.points);
        kept.gpa.free(kept.rests);
        kept.* = undefined;
    }

    /// Whether the run came so far that others can stand on it: one whose matrix no order factors leaves nothing.
    pub fn serves(kept: *const Kept) bool {
        return kept.topology != null;
    }

    /// Whether a run of `session` would build this topology itself, so that it may stand on it: the same queries, pins and
    /// demands on the matrix, on a circuit with the same unknowns, elements and ends, and per batch the same kernel, merges and
    /// grounded unknowns. False where nothing was left.
    pub fn holds(kept: *const Kept, session: Session) bool {
        if (!kept.serves()) return false;
        const own = kept.session.?;
        if (!std.meta.eql(own.overrides, session.overrides) or own.queries.len != session.queries.len) return false;
        for (own.queries, session.queries) |one, other| if (!std.meta.eql(one, other)) return false;
        return std.meta.eql(demandsOf(own), demandsOf(session)) and isShape(own.circuit, session.circuit);
    }

    /// Takes what a run of `session` leaves beside the topology, which is in its place where it did not stand on another's: `points`,
    /// an equal share for each row, of which `alone` says whether others may start there.
    /// Where the matrix has no order (`is_singular`) nothing is kept, and the topology goes too.
    pub fn take(kept: *Kept, session: Session, points: []const f64, alone: []const bool, is_singular: bool) Allocator.Error!void {
        if (is_singular) {
            if (kept.topology) |*topology| topology.deinit(kept.gpa);
            kept.topology = null;
            return;
        }
        kept.session = session;
        kept.points = try kept.gpa.dupe(f64, points);
        kept.rests = try kept.gpa.dupe(f64, points);
        const width = points.len / @max(alone.len, 1);
        for (alone, 0..) |is_alone, row| if (!is_alone) @memset(kept.points[row * width ..][0..width], std.math.nan(f64));
    }

    /// The topology with the values of `circuit`, one of its shape: what is its own lives in `memory`, and nobody frees it by `Topology.deinit`.
    pub fn topologyOf(kept: *const Kept, memory: Allocator, circuit: *const Circuit) Allocator.Error!Topology {
        var topology = kept.topology.?;
        topology.layout = try topology.layout.withCards(memory, circuit);
        topology.system = try technique.withValues(&kept.topology.?.system, memory, circuit, topology.layout);
        return topology;
    }

    /// The run that takes the place of one of `session` that no card ran: with the pins it has for that, null without. It stands on no run of the
    /// card's, and nothing of the first is kept.
    pub fn instead(session: Session) ?Session {
        var host = session;
        host.overrides = session.otherwise orelse return null;
        host.otherwise, host.beside = .{ null, null };
        if (session.keep) |kept| {
            const fresh: Kept = .{ .gpa = kept.gpa, .wants_points = kept.wants_points };
            kept.deinit();
            kept.* = fresh;
        }
        return host;
    }

    // ---- private ----

    /// What the matrix of a session hangs on beside its queries and pins.
    fn demandsOf(session: Session) struct { bool, bool, technique.Laying } {
        return .{ admission.mayClose(session.overrides, session.queries, session.parameters), admission.mayReplay(session.circuit, session.overrides, session.parameters), admission.layingOf(session) };
    }

    fn isShape(own: *const Circuit, circuit: *const Circuit) bool {
        if (own.unknown_count != circuit.unknown_count or own.batches.len != circuit.batches.len or own.parts.len != circuit.parts.len) return false;
        // Whatever has an order goes by the parts.
        for (own.parts, circuit.parts) |one, other| if (one.batch != other.batch or one.first != other.first or one.count != other.count) return false;
        const ends = .{
            .{ own.voltage_sources.plus, circuit.voltage_sources.plus },         .{ own.voltage_sources.minus, circuit.voltage_sources.minus },
            .{ own.resistors.a, circuit.resistors.a },                           .{ own.resistors.b, circuit.resistors.b },
            .{ own.coupling_capacitors.a, circuit.coupling_capacitors.a },       .{ own.coupling_capacitors.b, circuit.coupling_capacitors.b },
            .{ own.grounded_capacitors.node, circuit.grounded_capacitors.node },
        };
        inline for (ends) |pair| if (!std.mem.eql(NodeId, pair[0], pair[1])) return false;
        return for (own.batches, circuit.batches) |one, other| {
            if (one.kind != other.kind or one.grounded != other.grounded or one.card.len != other.card.len) break false;
            if (!std.mem.eql(u8, one.merges, other.merges) or !std.mem.eql(NodeId, one.terminals, other.terminals)) break false;
        } else true;
    }
};

/// What a run beside another takes from it: always the topology, and in `starts` the points its own start from, `Kept.points` of
/// that run or of another one that it holds. From far away Newton may come to another state than from nothing, so they are for values close to those.
pub const Beside = struct { kept: *const Kept, starts: []const f64 = &.{} };
