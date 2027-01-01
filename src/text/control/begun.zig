//! What the row at time zero holds of a transient that starts from given volts (`uic`): the core's report in; that row, which the core
//! has as it was told, with the circuit just after time zero in it, out. Every capacitor has its volts there and every coil its
//! current, but where a source that jumps goes through them, the sources are at their values, and all else follows from these. No
//! rule on the first steps gives that: a time constant shorter than the first of them is over when it ends. So it is solved: three
//! steps of backward Euler, a ten-thousandth of the first step long, on the line through the last two of which time zero lies. What a
//! jump puts through a capacitor in no time is over with the first of the three.
//! Cites: docs/DECISIONS.md NL43; ngspice 47 `dctran.c`, which prints no row at time zero.
//!
//! Contents:
//! - `pub fn isAsked(asks: []const Ask) bool`
//! - `pub fn settle(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asks: []const Ask, session: run.Session, report: *const run.Report) run.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const run = @import("run");
const Ask = @import("session.zig").Ask;
const Row = @import("session.zig").Row;

/// The part of a run's first step that one of the three is: short beside any time constant, long beside what rounding makes of a charge.
const part = 1e-4;

/// Whether any of `asks` starts from given volts: then what the run leaves of its circuit's shape (`Session.keep`) spares `settle` an order.
pub fn isAsked(asks: []const Ask) bool {
    return for (asks) |ask| {
        if (ask.starts_given) break true;
    } else false;
}

/// Writes the row at time zero of each result of `report`, which `session` gave, whose card starts from given volts. One whose first
/// step was not solved keeps the row it has, and one where the three steps are not has its first step's. Allocates from `arena` what goes
/// with the report, and scratch from `gpa`.
pub fn settle(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asks: []const Ask, session: run.Session, report: *const run.Report) run.Error!void {
    assert(asks.len == report.results.len);
    const rows = try arena.dupe(Row("tran"), session.parameters.tran);
    var queries: std.ArrayList(core.Query) = .empty;
    for (asks, session.queries, report.results) |ask, query, result| if (ask.starts_given and result.npoints > 1) {
        const step = part * result.data[result.varnames.len];
        const row = &rows[query.params];
        row.end, row.print_step, row.step_max, row.grid, row.method, row.published, row.trace = .{ 3 * step, step, step, .fixed, .backward_euler, .updated, 0 };
        try queries.append(arena, query);
    };
    if (queries.items.len == 0) return;
    var own = session;
    own.queries = queries.items;
    own.parameters.tran = rows;
    // A card has nothing to gain from three steps.
    if (own.overrides.evaluate != null) own.overrides.evaluate = .cpu;
    own.otherwise, own.worth, own.keep, own.beside = .{ null, null, null, null };
    if (if (session.beside) |beside| beside.kept else session.keep) |kept| if (kept.holds(own)) {
        own.beside = .{ .kept = kept };
    };
    const told = try run.run(gpa, arena, io, pool, null, own);
    var next: usize = 0;
    for (asks, report.results) |ask, result| if (ask.starts_given and result.npoints > 1) {
        const stride = result.varnames.len;
        const first = @constCast(result.data[1..stride]); // the report's own, which nobody else has yet
        const steps = told.results[next];
        if (told.statuses[next] == .complete and steps.npoints > 2) {
            const before, const last = .{ steps.data[(steps.npoints - 2) * stride ..][0..stride], steps.data[(steps.npoints - 1) * stride ..][0..stride] };
            for (first, before[1..], last[1..]) |*value, one, two| value.* = one - before[0] * (two - one) / (last[0] - before[0]);
        } else @memcpy(first, result.data[stride + 1 ..][0 .. stride - 1]);
        next += 1;
    };
}
