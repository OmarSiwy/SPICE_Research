//! Numbers drawn at random for a Monte Carlo: what is drawn for, a run and a
//! seed in; the number out. There is no generator whose state runs through a
//! deck: a number is a hash of the seed, the run, the path of the call, the
//! name of the parameter or element it is worked out for, and how many were
//! drawn for that before it. So a run is the same on any workers and alone,
//! and a device keeps its numbers when another part of the deck changes.
//! Cites: G. E. P. Box, M. E. Muller, "A note on the generation of random
//! normal deviates", Ann. Math. Statist. 29 (1958), 610-611; ngspice 47
//! `frontend/numparam/xpressn.c` (what each function does with a draw).
//!
//! Contents:
//! - `pub const Draw = struct`: which run, of which seed.
//!     - `pub fn isMove(draw: Draw) bool`, `pub fn repeats(draw: Draw) bool`
//! - `pub const Dice = struct`
//!     - `pub fn own(dice: *Dice, path: u64, what: What, name: Key) Owner`: what is drawn next is for `name`.
//!     - `pub fn even(dice: *Dice) f64`: from -1 to 1.
//!     - `pub fn isAbove(dice: *Dice) bool`: one of two.
//!     - `pub fn normal(dice: *Dice) f64`: of mean 0 and sigma 1.
//! - `pub const What = enum(u64)`: the kinds of thing that have names.
//! - `pub const Owner = struct`: what is drawn for, and how many were.
//! - `pub const Stray = struct`: how far a value strays about what it would be.
//!     - `pub fn from(stray: Stray, value: f64, dice: *Dice) f64`
//! - `pub const Drawn = struct`: what is known of a number that a deck draws.
//! - `pub const Names = struct`: the numbers that a deck draws.
//! - `pub const Given = struct`: numbers in place of those drawn.
//! - `pub fn pathOf(up: u64, name: Key) u64`: the path of a call named `name` inside `up`.
//! - `pub fn normalOf(seed: u64, run: u32, owner: Owner) f64`: the normal number that a run draws.
//! - `pub fn below(z: f64) f64`: how much of a normal spread lies under `z`.

const std = @import("std");
const Key = @import("names.zig").Key;
const Noted = @import("noted.zig").Noted;

/// Run `run` of the seed `seed`; `sigma`: how far every element strays, over its own value, where the deck asks for that.
/// `is_still`: the circuit that the runs spread about: every number drawn is a billionth of itself, so that what is drawn
/// apart stays apart, as two cards do that would else be one, by an amount that moves no answer.
/// `by_units`: every source and every resistor strays by one unit of its value, for a deck that draws nothing (`variation.units`).
/// `is_leveled`: a normal number has one of three values, 0 in two runs of three and root 3 of its sigma to either side in one of six: then mean, sigma and the next
/// three moments are a normal one's, its ends are not, and a transistor of one size has 27 cards and not one a run.
/// `names`: where the undrawn circuit says which numbers it asks for; `given`: these in place of what the run would draw.
pub const Draw = struct {
    seed: u64 = 1,
    run: u32,
    sigma: f64 = 0,
    is_still: bool = false,
    by_units: bool = false,
    is_leveled: bool = false,
    names: ?*Names = null,
    given: ?*const Given = null,

    /// Whether one number alone is moved.
    pub fn isMove(draw: Draw) bool {
        return if (draw.given) |given| given.all.len == 0 else false;
    }

    /// Whether other runs draw the same values for the devices of a size.
    pub fn repeats(draw: Draw) bool {
        return draw.is_leveled or draw.isMove();
    }
};

/// A resistor, a parameter and a model may have one name, and are not one.
pub const What = enum(u64) { call = 0, parameter = 1, element = 2, model = 3 };

/// What is drawn for, and how many were drawn for it.
pub const Owner = struct { hash: u64 = 0, drawn: u32 = 0 };

/// What a number is: normal, even between two ends, or one of them; and by which row of what was noted it moves the circuit (`netlist/noted.zig`),
/// the next one where it is drawn inside an expression.
pub const Drawn = struct { kind: enum { normal, even, side }, entry: u32 = 0 };

/// The numbers a deck asks for that may matter, in the order of its elaboration, and how many it asks for that a zero multiplies. They live in `arena`.
pub const Names = struct {
    arena: std.mem.Allocator,
    rows: std.AutoArrayHashMapUnmanaged(Owner, Drawn) = .empty,
    idle: u32 = 0,
    /// The circuit that is noted meanwhile.
    noted: ?*const Noted = null,
    is_short: bool = false,
};

/// Numbers that somebody chose, in sigmas of a normal one: `at` for the one in row `row` of `names`, and all others as in the undrawn circuit; or a whole
/// run's, a row each.
pub const Given = struct { names: *const Names, row: u32 = std.math.maxInt(u32), at: f64 = 0, all: []const f64 = &.{} };

/// A value that strays by a normal number drawn for `owner`: by `sigma`, or `is_share` of itself; without one by the share of the run (`.mc runs sigma`).
pub const Stray = struct {
    owner: Owner,
    sigma: ?f64 = null,
    is_share: bool = true,

    /// `value` in the run of `dice`, which draw for the owner from here on.
    pub fn from(stray: Stray, value: f64, dice: *Dice) f64 {
        dice.owner = stray.owner;
        const sigma = stray.sigma orelse dice.draw.sigma;
        return if (stray.is_share) value * (1 + sigma * dice.normal()) else value + sigma * dice.normal();
    }
};

/// The numbers of one run.
pub const Dice = struct {
    draw: Draw,
    owner: Owner = .{},
    /// How many were drawn where they may matter; those a zero multiplies do not.
    count: u64 = 0,
    zeros: u32 = 0,
    /// `zeros` where the parameter that is worked out began: whether it moves is its own to say, also where who asks first multiplies it by zero.
    silent: u32 = 0,

    /// From here on `name` of the call `path` is drawn for. Returns who was before: the caller puts it back in `owner`.
    pub fn own(dice: *Dice, path: u64, what: What, name: Key) Owner {
        const before = dice.owner;
        dice.owner = .{ .hash = pathOf(path +% @backingInt(what), name) };
        return before;
    }

    /// Evenly from -1 to 1, neither reached.
    pub fn even(dice: *Dice) f64 {
        if (dice.asked(.even, 1)) |z| return 2 * below(z) - 1;
        return dice.share() * (2 * dice.uniform() - 1);
    }

    /// One of two, as likely as the other.
    pub fn isAbove(dice: *Dice) bool {
        if (dice.asked(.side, 1)) |z| return z > 0;
        return 2 * dice.uniform() - 1 > 0;
    }

    /// Normally distributed, mean 0 and sigma 1. Never beyond 8.6 of them, for the least uniform number is 2^-54.
    pub fn normal(dice: *Dice) f64 {
        if (dice.asked(.normal, 2)) |z| return z;
        if (dice.draw.is_leveled and !dice.draw.is_still) {
            const which = dice.uniform();
            dice.owner.drawn += 1;
            return if (which > 1.0 / 3.0) 0 else if (which > 1.0 / 6.0) @sqrt(3.0) else -@sqrt(3.0);
        }
        const radius = @sqrt(-2 * @log(dice.uniform()));
        return dice.share() * radius * @cos(2 * std.math.pi * dice.uniform());
    }

    // ---- private ----

    /// Notes the number that is drawn next, where somebody wants to know; and what was given for it in place of the `uniforms` uniform ones it takes.
    fn asked(dice: *Dice, kind: @FieldType(Drawn, "kind"), uniforms: u32) ?f64 {
        if (dice.draw.names) |names| {
            if (dice.zeros > dice.silent) names.idle += 1 else if (!names.rows.contains(dice.owner)) {
                names.rows.put(names.arena, dice.owner, .{ .kind = kind, .entry = if (names.noted) |noted| @intCast(noted.count()) else 0 }) catch {
                    names.is_short = true;
                };
            }
        }
        const given = dice.draw.given orelse return null;
        const row = given.names.rows.getIndex(dice.owner);
        if (given.all.len == 0 and row != given.row) return null;
        dice.owner.drawn += uniforms;
        dice.count += @intFromBool(dice.zeros == 0);
        // One that a zero multiplied in the undrawn circuit is not there.
        return if (given.all.len == 0) given.at else if (row) |at| given.all[at] else 0;
    }

    fn share(dice: *const Dice) f64 {
        return if (dice.draw.is_still) 1e-9 else 1;
    }

    /// Evenly from 0 to 1, neither reached.
    fn uniform(dice: *Dice) f64 {
        defer dice.owner.drawn += 1;
        dice.count += @intFromBool(dice.zeros == 0);
        return uniformOf(dice.draw.seed, dice.draw.run, dice.owner);
    }
};

/// The path of what is called `name` inside `up`; the deck's own body is 0.
pub fn pathOf(up: u64, name: Key) u64 {
    return std.hash.Wyhash.hash(up, std.mem.asBytes(&name));
}

/// The normal number that run `run` of `seed` draws for `owner`.
pub fn normalOf(seed: u64, run: u32, owner: Owner) f64 {
    var dice: Dice = .{ .draw = .{ .seed = seed, .run = run }, .owner = owner };
    return dice.normal();
}

/// How much of a normal spread of mean 0 and sigma 1 lies under `z`: the density integrated by parts, whose terms fall from the `z^2`-th on.
pub fn below(z: f64) f64 {
    if (@abs(z) > 9) return if (z > 0) 1 else 0;
    var sum = z;
    var term = z;
    for (1..400) |k| {
        term *= z * z / @as(f64, @floatFromInt(2 * k + 1));
        if (sum + term == sum) break;
        sum += term;
    }
    return 0.5 + sum * @exp(-z * z / 2) / @sqrt(2 * std.math.pi);
}

// ---- private ----

/// Evenly from 0 to 1, neither reached.
fn uniformOf(seed: u64, run: u32, owner: Owner) f64 {
    const words = [_]u64{ run, owner.hash, owner.drawn };
    const bits = std.hash.Wyhash.hash(seed, std.mem.asBytes(&words)) >> 11;
    return (@as(f64, @floatFromInt(bits)) + 0.5) * 0x1p-53;
}

// ---- tests ----

test below {
    // Oracle: Abramowitz and Stegun, table 26.1.
    for ([_][2]f64{ .{ 0, 0.5 }, .{ 1, 0.841344746068543 }, .{ 2, 0.977249868051821 }, .{ 3, 0.998650101968370 }, .{ -1, 0.158655253931457 }, .{ 5, 0.999999713348428 } }) |row| try std.testing.expectApproxEqAbs(row[1], below(row[0]), 2e-15);
}
