//! Suite: the formulas of `.meas` and of `par()`. Cards in; that they are worth what a `.param` and a source's formula of the same
//! numbers are, and what is said of one that is not.
//! Cites: docs/DECISIONS.md NL45; ngspice 47's manual, 11.4.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const frontend = @import("frontend");
const output = @import("output");
const asked = @import("asked.zig");
const Builtin = @import("reader").builtin.Builtin;

// ---- private ----

/// What the cards of `text` measure of its one transient.
fn measured(arena: Allocator, notes: *frontend.Notes, text: []const u8) ![]const f64 {
    const told = try asked.answerWith(arena, notes, text);
    const values = try arena.alloc(f64, told.measures[0].len);
    output.measureValues(told.measures[0], .tran, told.wholes[0], values);
    return values;
}

// ---- tests ----

test "a formula of measurements is worth what it is in a .param, to the last bit" {
    // Oracle: the same formula with a parameter in the measurement's place, which the test "expressions bind and round as ngspice's formula does"
    // (src/text/reader/expression.zig) and research/frontend/expressions.py hold against ngspice. `#` is the one or the other.
    var formulas: std.ArrayList([]const u8) = .empty;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try formulas.appendSlice(a, &.{
        "1+2*#",         "(1+2)*#",       "2^#^2",         "-#^2",                "2*-#",           "#**3",                 "2*-#**2",           "1+-#^2",
        "1--#**2",       "1/-#**2",       "2**-#**2",      "--#**2",              "2*-#**2*3",      "2**-#",                "0 ? 1/0 : #",       "(#)^3",
        "pow(#,3)",      "pwr(#,3)",      "7%#",           "-7\\#",               "#\\2",           "1k+#",                 "1 ? # : 3",         "# ? 1 : 0 ? 2 : 3",
        "1<# && #<1||1", "!#+1",          "!!#",           "max(1,#)-min(1,#)",   "# * 2",          "# == 3",               "# != 3",            "(# < 3) ? 1 : 0",
        "twice(#)+4",    "twice(twice(#))", "sum(#, 2)",   "ln(exp(#))",          "sqrt(#*#)*(2 > #)", "#^#",                "pow(abs(#),#)",     "#%2.5",
        "max(1,#,2,#*2)", "abs(-#)",      "0*#",           "#/1",                 "#-#",            "log10(#*#)",           "3-#-1",             "2^-#*3",
        "#<=3",          "#>=3",          "(#>0)|(#<-1)",  "ternary_fcn(#>0,#,-#)", "1+(-#**2)",    "1+(-#)**2",            "(#-5)**3",          "1/#*3",
    });
    // Every function once more, a third of the number in each place, where each has a value; and `#` to it where two stand.
    for (std.enums.values(Builtin)) |function| {
        const name = @tagName(function);
        try formulas.append(a, switch (function.takes()[0]) {
            1 => if (function == .ln or function == .log or function == .log10 or function == .sqrt) try a.print("{s}(#*#/9)", .{name}) else if (function == .acosh) "acosh(1+#*#)" else try a.print("{s}(#/9)", .{name}),
            2 => try a.print("{s}(#/3,2)+{s}(2,#/3)", .{ name, name }),
            else => try a.print("{s}(#,#/3,2)", .{name}),
        });
    }
    for ([_][]const u8{ "3", "-2", "0.7" }) |number| {
        var text: std.ArrayList(u8) = .empty;
        try text.print(a, "bits\n.param k={s}\n.func twice(a) {{2*a}}\n.func sum(a,b) {{a+b}}\nv1 a 0 1\nr1 a 0 1k\n.tran 1n 10n\n.meas tran m param=k\n", .{number});
        for (formulas.items, 0..) |formula, k| {
            const of_parameter, const of_result = .{ try std.mem.replaceOwned(u8, a, formula, "#", "k"), try std.mem.replaceOwned(u8, a, formula, "#", "m") };
            try text.print(a, ".param x{d}={{{s}}}\n.meas tran p{d} param='x{d}'\n.meas tran y{d} param={{{s}}}\n", .{ k, of_parameter, k, k, k, of_result });
        }
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
        const values = try measured(a, &notes, text.items);
        try testing.expectApproxEqRel(try std.fmt.parseFloat(f64, number), values[0], 1e-15);
        for (formulas.items, 0..) |formula, k| {
            errdefer std.debug.print("{s} of {s}\n", .{ formula, number });
            try testing.expect(!std.math.isNan(values[1 + 2 * k]));
            try testing.expectEqual(@as(u64, @bitCast(values[1 + 2 * k])), @as(u64, @bitCast(values[2 + 2 * k])));
        }
    }
}

test "a par() is worth at every sample what a source of the same formula gives" {
    // Oracle: a B source beside it, which the model `bsource` computes in the circuit: their difference, at its largest. The first and the last
    // are powers that a parameter has otherwise. `v(a)` goes from -2 to 2.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const formulas = [_][]const u8{
        "v(a)**3",      "abs(v(a)-0.5)",     "max(v(a),v(b),0.3)",                "(v(a) > 0.1) ? v(b) : v(a)*2", "sqrt(v(a)*v(a)+1)", "tanh(v(a))*exp(v(b)/3)",
        "v(a,b)^2",     "-v(a)**2",          "sgn(v(a))*v(b)",                    "min(v(a),1)+floor(v(b))",      "part(v(a), 2)",     "i(v1)*3k+v(a)",
        "pow(v(a), 3)", "1/(2+v(a)*v(a))-k", "ternary_fcn(v(a) < v(b), 1, v(b))", "v(a)^1.5",
    };
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(a, "both\n.param k=0.25\n.func part(x, y) {x/(1+abs(x)*y)}\nv1 a 0 sin(0 2 1meg)\nv2 b 0 pwl(0 -1 1u 2.1)\nr1 a 0 1k\nr2 b 0 1k\n.tran 5n 1u\n");
    for (formulas, 0..) |formula, k| try text.print(a, "b{d} n{d} 0 v={s}\nrn{d} n{d} 0 1k\n.meas tran y{d} max par('abs(v(n{d})-({s}))')\n.meas tran z{d} pp par('{s}')\n", .{ k, k, formula, k, k, k, k, formula, k, formula });
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const values = try measured(a, &notes, text.items);
    for (formulas, 0..) |formula, k| {
        errdefer std.debug.print("{s}: off by {e}, of {e}\n", .{ formula, values[2 * k], values[2 * k + 1] });
        // Newton is done with a source within reltol of its volts; a jump between two samples is at the same one in both.
        try testing.expect(values[2 * k] <= 2e-3 * values[2 * k + 1]);
        try testing.expect(values[2 * k + 1] > 0.1);
    }
}

test "a formula may stand wherever a measurement takes a value, and one of a result that failed fails" {
    // Oracle: by hand: v(a) is the time in microseconds, and v(a) = 9 never comes. A `max`, a comparison and a `? :` would each make a number of nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const nan = std.math.nan(f64);
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const values = try measured(arena.allocator(), &notes,
        \\ramp
        \\.func half(x) {x/2}
        \\v1 a 0 pwl(0 0 10u 10)
        \\r1 a 0 1k
        \\.tran 10n 8u 0 10n
        \\.meas tran two when v(a)=2
        \\.meas tran never when v(a)=9
        \\.meas tran four find v(a) at='max(two, 4u)'
        \\.meas tran one find v(a) at=half(two)
        \\.meas tran late when v(a)=max(four,half(1)) rise=1
        \\.meas tran mean avg v(a) from='(two > 1u) ? two : 0' to=two+2u
        \\.meas tran pace max par('v(a)/(time+1u)')
        \\.meas tran greatest param='max(3, never)'
        \\.meas tran is_low param='(never < 3) ? 1 : 0'
        \\.meas tran neither param='!never'
        \\.meas tran behind find v(a) at='min(never, 1u)'
        \\.tran 10n 8u 0 10n
    );
    for ([_]f64{ 2e-6, nan, 4, 1, 4e-6, 3, 8e6 / 9.0, nan, nan, nan, nan }, values, 0..) |due, value, k| {
        errdefer std.debug.print("card {d}: {e}\n", .{ k, value });
        if (std.math.isNan(due)) try testing.expect(std.math.isNan(value)) else try testing.expectApproxEqRel(due, value, 1e-3);
    }
}

test "a formula of results that cannot be worked out is refused in words" {
    // Oracle: by hand.
    const opens: [40]u8 = @splat('(');
    const sums: [40][3]u8 = @splat("1+(".*);
    const closes: [40]u8 = @splat(')');
    const nested: [14][3]u8 = @splat("sq(".*);
    for ([_][2][]const u8{
        .{ "param='v(a)*2'", "'v(' is a curve, and this is worked out once" },
        .{ "param='i(v1)*2'", "'i(' is a curve, and this is worked out once" },
        .{ "param='nobody*2'", "no parameter is called 'nobody'" },
        .{ "param='w(top)'", "no function is called 'w'" },
        .{ "param='of(1)'", "'v(' is a curve" },
        .{ "param='top >'", "a value is missing" },
        .{ "param='(top < 3 ? 1 : 0'", "a '(' without its ')'" },
        .{ "param='1/0'", "this comes to inf" },
        .{ "max par('w(1)')", "no function is called 'w'" },
        .{ "max par('top*v(a)')", "no parameter is called 'top'" },
        .{ "max par('v(a) v(a)')", "the expression has no closing '" },
        .{ "max par('v(a)'", "a 'par(' without its ')'" },
        .{ "max abs(v(a))", "'abs(' is no quantity: 'v(', 'i(', 'par('" },
        .{ "when abs(v(a))=1", "'abs(' is no quantity: 'v(', 'i(', 'par('" },
        .{ "param='" ++ std.mem.asBytes(&nested) ++ "top" ++ closes[0..14] ++ "'", "this formula is too long" },
        .{ "param='" ++ std.mem.asBytes(&sums) ++ "top" ++ closes ++ "'", "this formula is too long" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("wrong\n.func sq(x) {{x*x}}\n.func of(v) {{v(1)}}\nv1 a 0 1\nr1 a 0 1\n.tran 1n 5n\n.meas tran top max v(a)\n.meas tran y {s}\n", .{case[0]});
        try testing.expectError(error.Refused, asked.answerWith(arena.allocator(), &notes, text));
        errdefer std.debug.print("said: {s}\n", .{notes.rows.items[0].text});
        // Of a function its own line is told.
        const line: u32 = if (std.mem.startsWith(u8, case[0], "param='of")) 3 else 8;
        try testing.expectEqual(line, notes.rows.items[0].line);
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
    }
    // Brackets alone wait for nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const values = try measured(arena.allocator(), &notes, "deep\nv1 a 0 1\nr1 a 0 1\n.tran 1n 5n\n.meas tran top max v(a)\n.meas tran y param='" ++ opens ++ "top" ++ closes ++ "'\n");
    try testing.expectEqual(values[0], values[1]);
}
