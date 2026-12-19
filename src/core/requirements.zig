//! Requirement codes R1 to R11: what an analysis needs from the formulation
//! underneath it. An analysis declares the set it requires; a technique, a
//! solver and a device model each declare the set they provide. An unmet
//! requirement between analysis, technique and solver is a compile error
//! (`assertMet`); one that depends on the devices a circuit holds is a
//! refusal at circuit build (`missing`), never a silent fallback.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 6 (the codes and
//! their meanings); build brief 4.5.
//!
//! Contents:
//! - `pub const Code = enum(u8)`: R1 to R11; the backing integer is the R number.
//! - `pub const Set = std.EnumSet(Code)`: a set of codes.
//! - `pub fn missing(required: Set, provided: Set) Set`: the codes not provided.
//! - `pub fn assertMet(comptime who: []const u8, comptime required: Set, comptime provided: Set) void`: the comptime check.

const std = @import("std");
const assert = std.debug.assert;

/// One requirement. `@backingInt(code)` is its number in the research
/// collection, so `.adjoint_solves` is R5.
pub const Code = enum(u8) {
    /// R1: the residual is written f(x, t) + dq(x)/dt = 0, with q as charges and fluxes.
    fq_split = 1,
    /// R2: each device gives G = df/dx and C = dq/dx analytically.
    analytic_jacobians = 2,
    /// R3: at least continuous first derivatives.
    smoothness = 3,
    /// R4: index at most 1 and a consistent start.
    index_one = 4,
    /// R5: solve A^T y = b with the same factors.
    adjoint_solves = 5,
    /// R6: factor G + jwC at many frequencies.
    complex_solves = 6,
    /// R7: per-device noise sources with bias dependence.
    noise_definitions = 7,
    /// R8: G(t) and C(t) stored along a trajectory.
    time_varying_linearisation = 8,
    /// R9: a Jacobian-times-vector product without the assembled matrix.
    matrix_free = 9,
    /// R10: the circuit split into blocks or latent regions.
    partitioning = 10,
    /// R11: explicit ports with a reference impedance.
    ports = 11,
};

/// A set of requirement codes. Build one with `.initMany(&.{ .fq_split, .adjoint_solves })`.
pub const Set = std.EnumSet(Code);

/// The codes of `required` that `provided` lacks; empty when the requirement is met.
pub fn missing(required: Set, provided: Set) Set {
    const lacking = required.differenceWith(provided);
    assert(lacking.subsetOf(required));
    return lacking;
}

/// Fails the build unless `provided` covers `required`. `who` names the
/// combination in the message, which lists every missing code as
/// `R<number> (<name>)`. Call it where an analysis, a technique and a solver
/// are combined, with `provided` the union of what the technique and the
/// solver declare.
pub fn assertMet(comptime who: []const u8, comptime required: Set, comptime provided: Set) void {
    comptime {
        var lacking = missing(required, provided);
        if (lacking.count() == 0) return;
        var message: []const u8 = who ++ ": requires";
        var codes = lacking.iterator();
        while (codes.next()) |code| {
            message = message ++ std.fmt.comptimePrint(" R{d} ({s})", .{ @backingInt(code), @tagName(code) });
        }
        @compileError(message ++ ", which the combination does not provide");
    }
}

comptime {
    assert(@typeInfo(Code).@"enum".field_names.len == 11);
    assert(@backingInt(Code.ports) == 11);
}

// ---- tests ----

test missing {
    // Oracle: set difference worked by hand on three cases.
    const required: Set = .initMany(&.{ .fq_split, .adjoint_solves, .complex_solves });
    const provided: Set = .initMany(&.{ .fq_split, .complex_solves, .ports });
    try std.testing.expect(missing(required, provided).eql(.initOne(.adjoint_solves)));
    try std.testing.expect(missing(required, required).eql(.empty));
    try std.testing.expect(missing(.empty, provided).eql(.empty));
}

test assertMet {
    // Oracle: a met requirement compiles; the unmet case is tests/compile_fail/requirement_unmet.zig.
    comptime assertMet("ac on mna", .initMany(&.{ .fq_split, .complex_solves }), .initMany(&.{ .fq_split, .complex_solves, .adjoint_solves }));
}
