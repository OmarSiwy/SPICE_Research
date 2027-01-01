//! An expression over results, a `param=` of a `.meas` or a `par()`, written down while the evaluator reads it: calls on numbers, on
//! results and on each other in; the postfix operations that the output layer runs, once or at every sample, out. What is called is the
//! evaluator's own arithmetic, so that a formula of results is worth to the last bit what a `.param` of the same numbers is.
//! Cites: ngspice 47 `frontend/inpcom.c` (a `par()` is a B source there, so its powers are a source's) and `frontend/com_measure2.c`.
//!
//! Contents:
//! - `pub const Measured = struct`
//!     - `pub fn leaf(measured: *Measured, arena: Allocator, op: core.MeasureOp) Allocator.Error!f64`
//!     - `pub fn operation(measured: *Measured, arena: Allocator, operator: Operator, x: f64, y: f64) Allocator.Error!f64`
//!     - `pub fn call(measured: *Measured, arena: Allocator, known: Builtin, given: []const f64) Allocator.Error!f64`
//!     - `pub fn step(measured: *Measured, arena: Allocator, comptime code: formulas.Code, given: []const f64) Allocator.Error!f64`
//!     - `pub fn postfix(measured: *const Measured, arena: Allocator, value: f64) (Allocator.Error || error{TooLong})![]const core.MeasureOp`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const builtins = @import("builtin.zig");
const formulas = @import("formula.zig");
const Builtin = builtins.Builtin;
const Cursor = @import("cursor.zig").Cursor;
const Error = @import("notes.zig").Notes.Error;
const Operator = @import("operator.zig").Operator;
const apply = @import("operator.zig").apply;

/// The results an expression names and what it computes with them, each after those it takes. Each operation gives the value that
/// stands for it (`formula.following`).
pub const Measured = struct {
    /// Who knows the results, and how it is asked whether `word`, which the cursor stands behind, begins one: then it moves the
    /// cursor past it. An empty `word`: the cursor stands at what is no name, an `@`.
    asker: *anyopaque,
    leafAt: *const fn (asker: *anyopaque, cursor: *Cursor, word: []const u8) Error!?core.MeasureOp,
    /// Whether a power keeps the sign of its base, as in a source, or is of the size, as in a parameter.
    by_source: bool,
    steps: std.ArrayList(Step) = .empty,

    const Step = struct { op: core.MeasureOp, given: []const f64 = &.{} };

    /// Writes down a result.
    pub fn leaf(measured: *Measured, arena: Allocator, op: core.MeasureOp) Allocator.Error!f64 {
        assert(op != .call);
        return measured.append(arena, .{ .op = op });
    }

    /// Writes down `x operator y`. Asserts an operator on two values.
    pub fn operation(measured: *Measured, arena: Allocator, operator: Operator, x: f64, y: f64) Allocator.Error!f64 {
        const plain: ?core.MeasureOp = switch (operator) {
            .plus => .add,
            .minus => .sub,
            .times => .mul,
            .over => .div,
            else => null,
        };
        if (plain) |op| return measured.append(arena, .{ .op = op, .given = try arena.dupe(f64, &.{ x, y }) });
        return measured.calling(arena, switch (operator) {
            .question, .none, .plus, .minus, .times, .over => unreachable,
            inline else => |same| if (same == .power and measured.by_source) powerOf(.operator) else struct {
                fn called(given: []const f64) f64 {
                    return apply(same, given[0], given[1]);
                }
            }.called,
        }, &.{ x, y });
    }

    /// Writes down a call of `known`.
    pub fn call(measured: *Measured, arena: Allocator, known: Builtin, given: []const f64) Allocator.Error!f64 {
        return measured.calling(arena, switch (known) {
            inline else => |same| if ((same == .pow or same == .pwr) and measured.by_source) powerOf(if (same == .pow) .pow else .pwr) else struct {
                fn called(arguments: []const f64) f64 {
                    return same.of(arguments);
                }
            }.called,
        }, given);
    }

    /// Writes down `code`, what an expression has beside operators on two values and functions: a sign, a `!`, a choice.
    pub fn step(measured: *Measured, arena: Allocator, comptime code: formulas.Code, given: []const f64) Allocator.Error!f64 {
        return measured.calling(arena, struct {
            fn called(values: []const f64) f64 {
                var all: [3]f64 = @splat(0);
                @memcpy(all[0..values.len], values);
                return code.of(all);
            }
        }.called, given);
    }

    /// `value` in postfix order, in `arena`. Errors: `TooLong`, past `operations_max` or `core.measure_stack`.
    pub fn postfix(measured: *const Measured, arena: Allocator, value: f64) (Allocator.Error || error{TooLong})![]const core.MeasureOp {
        // Each before those it takes, the last of them first; turned round that is the order they run in.
        var ops: std.ArrayList(core.MeasureOp) = .empty;
        var due: std.ArrayList(f64) = .empty;
        try due.append(arena, value);
        while (due.pop()) |next| {
            if (ops.items.len == operations_max) return error.TooLong;
            if (formulas.isFollowing(next)) {
                const row = &measured.steps.items[formulas.rowOf(next)];
                try ops.append(arena, row.op);
                try due.appendSlice(arena, row.given);
            } else try ops.append(arena, .{ .num = next });
        }
        std.mem.reverse(core.MeasureOp, ops.items);
        var waiting: usize = 0;
        for (ops.items) |op| {
            waiting = waiting + 1 - @as(usize, switch (op) {
                .num, .measure, .vector => 0,
                .add, .sub, .mul, .div => 2,
                .call => |one| one.takes,
            });
            if (waiting > core.measure_stack) return error.TooLong;
        }
        assert(waiting == 1);
        return ops.items;
    }

    // ---- private ----

    fn calling(measured: *Measured, arena: Allocator, of: Function, given: []const f64) Allocator.Error!f64 {
        assert(given.len > 0);
        return measured.append(arena, .{ .op = .{ .call = .{ .of = of, .takes = @intCast(given.len) } }, .given = try arena.dupe(f64, given) });
    }

    fn append(measured: *Measured, arena: Allocator, row: Step) Allocator.Error!f64 {
        try measured.steps.append(arena, row);
        return formulas.following(measured.steps.items.len - 1);
    }
};

const Function = @FieldType(core.MeasureCall, "of");

/// The most operations of one formula: a `.func` that names its argument twice doubles what that is at each call inside another.
const operations_max = 10_000;

// ---- private ----

/// A power as a source has it.
fn powerOf(comptime how: builtins.Power) Function {
    return struct {
        fn called(given: []const f64) f64 {
            return builtins.powerInSource(how, given[0], given[1]);
        }
    }.called;
}
