//! Compile-fail case: an analysis whose requirements the combination does
//! not provide. Must fail listing every missing code by number and name.
//! Cites: build brief 4.5 ("An unmet requirement between analysis, technique
//! and solver is a compile error").
//!
//! Contents: one comptime check.

const core = @import("core");

comptime {
    core.requirements.assertMet(
        "pss on tableau",
        .initMany(&.{ .fq_split, .adjoint_solves, .matrix_free }),
        .initMany(&.{.fq_split}),
    );
}
