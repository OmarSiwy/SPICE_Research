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
//! - `pub const Dice = struct`
//!     - `pub fn own(dice: *Dice, path: u64, what: What, name: Key) Owner`: what is drawn next is for `name`.
//!     - `pub fn even(dice: *Dice) f64`: from -1 to 1.
//!     - `pub fn normal(dice: *Dice) f64`: of mean 0 and sigma 1.
//! - `pub const What = enum(u64)`: the kinds of thing that have names.
//! - `pub const Owner = struct`: what is drawn for, and how many were.
//! - `pub const Stray = struct`: how far a value strays about what it would be.
//!     - `pub fn from(stray: Stray, value: f64, dice: *Dice) f64`
//! - `pub fn pathOf(up: u64, name: Key) u64`: the path of a call named `name` inside `up`.

const std = @import("std");
const Key = @import("names.zig").Key;

/// Run `run` of the seed `seed`; `sigma`: how far every element strays, over its own value, where the deck asks for that.
/// `is_still`: the circuit that the runs spread about: every number drawn is a billionth of itself, so that what is drawn
/// apart stays apart, as two cards do that would else be one, by an amount that moves no answer.
/// `by_units`: every source and every resistor strays by one unit of its value, for a deck that draws nothing (`variation.units`).
pub const Draw = struct { seed: u64 = 1, run: u32, sigma: f64 = 0, is_still: bool = false, by_units: bool = false };

/// A resistor, a parameter and a model may have one name, and are not one.
pub const What = enum(u64) { call = 0, parameter = 1, element = 2, model = 3 };

/// What is drawn for, and how many were drawn for it.
pub const Owner = struct { hash: u64 = 0, drawn: u32 = 0 };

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

    /// From here on `name` of the call `path` is drawn for. Returns who was before: the caller puts it back in `owner`.
    pub fn own(dice: *Dice, path: u64, what: What, name: Key) Owner {
        const before = dice.owner;
        dice.owner = .{ .hash = pathOf(path +% @backingInt(what), name) };
        return before;
    }

    /// Evenly from -1 to 1, neither reached.
    pub fn even(dice: *Dice) f64 {
        return dice.share() * (2 * dice.uniform() - 1);
    }

    /// Normally distributed, mean 0 and sigma 1. Never beyond 8.6 of them, for the least uniform number is 2^-54.
    pub fn normal(dice: *Dice) f64 {
        const radius = @sqrt(-2 * @log(dice.uniform()));
        return dice.share() * radius * @cos(2 * std.math.pi * dice.uniform());
    }

    // ---- private ----

    fn share(dice: *const Dice) f64 {
        return if (dice.draw.is_still) 1e-9 else 1;
    }

    /// Evenly from 0 to 1, neither reached.
    fn uniform(dice: *Dice) f64 {
        const words = [_]u64{ dice.draw.run, dice.owner.hash, dice.owner.drawn };
        dice.owner.drawn += 1;
        dice.count += @intFromBool(dice.zeros == 0);
        const bits = std.hash.Wyhash.hash(dice.draw.seed, std.mem.asBytes(&words)) >> 11;
        return (@as(f64, @floatFromInt(bits)) + 0.5) * 0x1p-53;
    }
};

/// The path of what is called `name` inside `up`; the deck's own body is 0.
pub fn pathOf(up: u64, name: Key) u64 {
    return std.hash.Wyhash.hash(up, std.mem.asBytes(&name));
}
