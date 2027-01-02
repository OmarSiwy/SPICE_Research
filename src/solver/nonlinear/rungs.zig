//! The rungs of the operating point's continuation ladder and what bounds
//! them: SPICE's accuracy options in; the options the ladder reads and the
//! most iterations it can take, and the record a climb leaves, out. The
//! ladder itself is `continuation.zig`.
//! Cites: ngspice 45.2 `cktop.c`, whose constants these are; docs/DECISIONS.md
//! C1 to C11.
//!
//! Contents:
//! - `pub const Rung = enum(u8)`: plain Newton, gmin stepping, the devices' own, source stepping, a transient.
//! - `pub const Record = struct`: how one lane's operating point was reached.
//!     - `pub fn total(record: Record) u64`
//! - `pub const Options = struct`: the accuracy options the ladder reads.
//!     - `pub fn of(accuracy: core.Accuracy) Options`
//!     - `pub fn iterationsMax(options: Options) u64`
//! - `pub const dynamic_gmin_start`
//! - `pub const dynamic_factor_min`
//! - `pub const device_factor_min`
//! - `pub const sources_off_gmin_ratio`
//! - `pub const sources_off_decades`
//! - `pub const source_raise_first`
//! - `pub const source_raise_max`
//! - `pub const source_raise_min`
//! - `pub const source_gap_min`
//! - `pub const source_failures_max`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const balance = @import("balance.zig");
const Undecided = @import("undecided.zig").Undecided;

/// A rung of the ladder: what made a lane's operating point.
pub const Rung = enum(u8) {
    plain,
    gmin,
    /// The devices' own `gmin`, stepped.
    device_gmin,
    source,
    /// Newton from where the circuit settled in time.
    transient,
};

/// How one lane's operating point was reached.
pub const Record = struct {
    /// The row that kept the lane from its last refused point, or that misses most where it gave up; null where none was.
    unbalanced: ?balance.Missing = null,
    /// The first device whose model stopped at the last point where one did, counted through the batches in their order, or `maxInt`.
    stopped: u32 = std.math.maxInt(u32),
    /// Whether the circuit has nodes without a DC path, whose charge alone
    /// says where they stand, or nothing where the lane failed (DECISIONS C13).
    adrift: bool = false,
    /// The first node that nothing holds at the point the lane came to, though something would at others (DECISIONS C18).
    stray: ?u32 = null,
    /// Whether the point stands on a system with the sums of wires that are too weakly held for its own rows (DECISIONS C27): what starts from it has to as well.
    summed: bool = false,
    /// The coil that closes a loop of coils and sources, whose flux alone says what goes round, of several the one with the most current; `maxInt` where the
    /// point needed none. And whether anything goes round (DECISIONS C23).
    loop: u32 = std.math.maxInt(u32),
    goes_round: bool = false,
    /// The cells of the point that stand between two states (DECISIONS C15);
    /// of a sweep its first point's.
    undecided: Undecided = .{},
    /// The first node of a nodeset that the point does not keep, or `maxInt` (DECISIONS C22); of a sweep its first point's.
    forsaken: u32 = std.math.maxInt(u32),
    /// The rung the lane converged on; null while it has not.
    converged_on: ?Rung = null,
    /// Newton iterations each rung took; a nodeset hold's are plain Newton's.
    iterations: std.enums.EnumArray(Rung, u32) = .initFill(0),
    /// The last unknown whose pivot was taken under `pivtol` on the way, by
    /// its number: the matrix had digits all the same (DECISIONS K26).
    small_pivot: ?u32 = null,

    /// Newton iterations of every rung together.
    pub fn total(record: Record) u64 {
        var sum: u64 = 0;
        for (record.iterations.values) |count| sum += count;
        assert(sum >= record.iterations.get(.plain));
        return sum;
    }
};

/// The accuracy options the ladder reads, SPICE's own.
pub const Options = struct {
    gmin: f64,
    gminsteps: u16,
    srcsteps: u16,
    gminfactor: f64,
    itl1: u16,
    itl2: u16,
    itl4: u16,
    /// Whether the circuit has devices that read `gmin`, and so a rung that
    /// steps theirs.
    device_gmin: bool = false,

    /// The ladder's options under `accuracy`.
    /// Asserts that the options are in range (`core.accuracy.invalidOption`).
    pub fn of(accuracy: core.Accuracy) Options {
        assert(accuracy.gmin > 0);
        assert(accuracy.gminfactor > 1);
        assert(accuracy.itl2 >= 1);
        return .{
            .gmin = accuracy.gmin,
            .gminsteps = accuracy.gminsteps,
            .srcsteps = accuracy.srcsteps,
            .gminfactor = accuracy.gminfactor,
            .itl1 = accuracy.itl1,
            .itl2 = accuracy.itl2,
            .itl4 = accuracy.itl4,
        };
    }

    /// The most Newton iterations one lane can take on the ladder in its
    /// batch, which it leaves for the devices' own gmin and what follows:
    /// every solve its rules allow, each at its limit. The rules bound it,
    /// not a cap of this core's: dynamic gmin divides its diagonal by at
    /// least the fourth root of 1.00005 on every converged rung and gives
    /// up after a run of fourth roots takes its factor under 1.00005;
    /// Gillespie's raise advances the sources by at least 1e-7 / 1.5 on
    /// every converged solve but the one after a failure, and gives up once
    /// failures take the raise under 1e-7.
    pub fn iterationsMax(options: Options) u64 {
        const itl1: u64 = options.itl1;
        const itl2: u64 = options.itl2;
        const floor = @log(dynamic_factor_min) / 4.0;
        const descent = @max(0, @log(dynamic_gmin_start / options.gmin));
        const gmin_successes: u64 = @intFromFloat(@ceil(descent / floor) + 2);
        const gmin_failures: u64 = @intFromFloat(@ceil(std.math.log(f64, 4, @log(options.gminfactor) / @log(dynamic_factor_min))) + 2);
        const gmin_solves: u64 = switch (options.gminsteps) {
            0 => 0,
            1 => gmin_successes * (gmin_failures + 1),
            else => @as(u64, options.gminsteps) + 1,
        };
        const advances: u64 = @intFromFloat(@ceil(1.5 / source_raise_min) + 1);
        const source_solves: u64 = switch (options.srcsteps) {
            0 => 0,
            1 => 1 + sources_off_decades + 1 + advances * (2 * source_failures_max + 1),
            else => @as(u64, options.srcsteps) + 1,
        };
        const final: u64 = if (options.gminsteps == 0) 0 else itl1;
        return itl1 + gmin_solves * itl2 + final + source_solves * itl2;
    }
};

/// `dynamic_gmin`'s first good gmin; its first rung is this over `gminfactor`.
pub const dynamic_gmin_start = 1e-2;
/// The smallest factor `dynamic_gmin` steps by before it gives up.
pub const dynamic_factor_min = 1.00005;
/// The factor a hard rung of `new_gmin` leaves at the least.
pub const device_factor_min = 3;
/// `gillespie_src`'s sources-off gmin, over `gmin`: ten decades.
pub const sources_off_gmin_ratio = 1e10;
/// The decades below that the sources-off solve steps through (eleven solves).
pub const sources_off_decades = 10;
/// `gillespie_src`'s first raise.
pub const source_raise_first = 0.001;
/// The largest raise a failure leaves.
pub const source_raise_max = 0.01;
/// The raise under which source stepping gives up.
pub const source_raise_min = 1e-7;
/// The smallest failed step from the last good source share before it gives up.
pub const source_gap_min = 1e-8;
/// Failures in a row a raise can take before it falls under `source_raise_min`.
pub const source_failures_max = 8;
