//! Compile-fail case: a stage point that writes the committed device
//! state it was handed. A stage sees committed state only through
//! `events.state.View`, whose slice is read-only, so the write must not
//! compile.
//! Cites: build brief 4.7 ("a stage point never commits device state").
//!
//! Contents: one exported function that forces the write's analysis.

const solver = @import("solver");

// ---- private ----

export fn stageCommits(committed: [*]const f64) void {
    const stage: solver.integrate.Stage = .{
        .theta = 1,
        .weights = solver.integrate.coefficients.weights(.trapezoid, 1e-9, 1e-9),
        .state = .{ .committed = committed[0..1], .lane_count = 1 },
    };
    stage.state.committed[0] = 0;
}
