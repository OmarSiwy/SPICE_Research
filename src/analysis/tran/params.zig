//! What one transient is asked: its end, step, start, grid, method, held
//! source and crossings. Read by the transient and re-exported there.
//!
//! Contents:
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Start = union(enum)`: where a lane starts.
//! - `pub const Published = enum(u8)`: the point of a converged step a row publishes.
//! - `pub const Crossing = struct`: a level a node's crossing of is an event.
//! - `pub const Params = struct`: one transient.

const core = @import("core");
const integrate = @import("solver").integrate;
const clock = integrate.clock;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// Where a lane starts at t = 0.
pub const Start = union(enum) {
    /// At the operating point of this row of the session's `op` table,
    /// solved first; it must be the circuit with the same source override.
    operating_point: u32,
    /// At these unknowns, one per unknown of the circuit, at rest: ngspice's
    /// `uic` with every unknown given. The caller owns them for the run.
    initial: []const f64,
};

/// Which point of a converged step is published (`integrate.published`).
pub const Published = integrate.published.Published;

/// A level whose crossing by a node's voltage is an event (`integrate.watch`).
pub const Crossing = integrate.watch.Crossing;

/// One transient.
pub const Params = struct {
    /// The end of the run, in seconds.
    end: f64,
    /// ngspice's print step `tstep`: it sizes the first step and, by
    /// default, the longest; the step of a fixed grid.
    print_step: f64,
    /// The longest step; 0 takes ngspice's `min(print_step, end / 50)`.
    step_max: f64 = 0,
    start: Start = .{ .operating_point = 0 },
    grid: clock.Grid = .ngspice,
    /// The point of each converged step the row publishes; null leaves it
    /// to the run: `.updated` in a window of steps, else ngspice's,
    /// `.linearised` (`integrate.published`). With `grid = .ngspice`,
    /// `.linearised` is ngspice mode (DECISIONS SC7).
    published: ?Published = null,
    /// The method: `.trapezoid` (ngspice's default) or `.gear2`, each
    /// opening at backward Euler; `.backward_euler` throughout on a fixed grid only.
    method: integrate.coefficients.Method = .trapezoid,
    /// The source whose value this lane holds constant at `volts`, or `none`.
    source: SourceId = .none,
    volts: f64 = 0,
    /// The crossings this lane watches; the caller owns them for the run.
    crossings: []const Crossing = &.{},
};
