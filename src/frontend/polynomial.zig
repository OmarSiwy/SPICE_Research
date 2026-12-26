//! The polynomial of a POLY: its coefficients in the order a card writes them in; its terms, and the operations that work
//! them out, out. The coefficients are those of 1, then of every product of one control, then of two, and so on, each
//! degree from the first control's power down: a, b, a^2, ab, b^2, a^3 of two.
//! Cites: ngspice 47 `xspice/icm/spice2poly/icm_spice2poly/cfunc.mod` (`nxtpwr`, the order SPICE 2G6 has).
//!
//! Contents:
//! - `pub const Term = struct`: a coefficient and the power of each control beside it.
//! - `pub fn termsOf(arena: Allocator, controls: usize, coefficients: []const f64) Allocator.Error![]const Term`
//! - `pub fn sum(formula: *Formula, arena: Allocator, inputs: []const f64, terms: []const Term) Allocator.Error!f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const formulas = @import("formula.zig");
const Formula = formulas.Formula;

/// `coefficient` times each control to its power.
pub const Term = struct { coefficient: f64, powers: []const u32 };

/// The terms of `coefficients` over `controls` controls, those of zero left out.
pub fn termsOf(arena: Allocator, controls: usize, coefficients: []const f64) Allocator.Error![]const Term {
    assert(controls > 0);
    const powers = try arena.alloc(u32, controls);
    @memset(powers, 0);
    var terms: std.ArrayList(Term) = .empty;
    for (coefficients) |coefficient| {
        if (coefficient != 0) try terms.append(arena, .{ .coefficient = coefficient, .powers = try arena.dupe(u32, powers) });
        // The next product: one power goes from the last control but one that has any to the one behind it, with all the last had.
        const last = powers[controls - 1];
        powers[controls - 1] = 0;
        var at = controls - 1;
        while (at > 0 and powers[at - 1] == 0) at -= 1;
        if (at > 0) powers[at - 1] -= 1;
        powers[at] = last + 1;
    }
    return terms.items;
}

/// What `terms` come to at `inputs`, a value of `formula` or a number each: Horner's rule, a control at a time.
pub fn sum(formula: *Formula, arena: Allocator, inputs: []const f64, terms: []const Term) Allocator.Error!f64 {
    if (terms.len == 0) return 0;
    if (inputs.len == 0) {
        assert(terms.len == 1);
        return terms[0].coefficient;
    }
    var degree: u32 = 0;
    for (terms) |term| degree = @max(degree, term.powers[0]);
    var made: f64 = 0;
    const same = try arena.alloc(Term, terms.len);
    while (true) : (degree -= 1) {
        var count: usize = 0;
        for (terms) |term| if (term.powers[0] == degree) {
            same[count] = .{ .coefficient = term.coefficient, .powers = term.powers[1..] };
            count += 1;
        };
        // What stands deeper goes first: the evaluation's stack is short.
        const rest = try sum(formula, arena, inputs[1..], same[0..count]);
        made = if (formulas.isFollowing(made)) try plus(formula, arena, made, rest) else try plus(formula, arena, rest, made);
        if (degree == 0) return made;
        made = try times(formula, arena, made, inputs[0]);
    }
}

// ---- private ----

fn plus(formula: *Formula, arena: Allocator, a: f64, b: f64) Allocator.Error!f64 {
    if (a == 0) return b;
    if (b == 0) return a;
    if (!formulas.isFollowing(a) and !formulas.isFollowing(b)) return a + b;
    return formula.record(arena, .plus, &.{ a, b });
}

fn times(formula: *Formula, arena: Allocator, a: f64, b: f64) Allocator.Error!f64 {
    if (a == 0 or b == 0) return 0;
    if (a == 1) return b;
    if (b == 1) return a;
    if (!formulas.isFollowing(a) and !formulas.isFollowing(b)) return a * b;
    return formula.record(arena, .times, &.{ a, b });
}
