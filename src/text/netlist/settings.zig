//! What the options of a deck say of the values of its circuit, and what of that the card of a device hears.
//!
//! Contents:
//! - `pub const absolute_zero`: in degrees Celsius.
//! - `pub const Settings = struct`: what options say of values.
//!     - `pub fn tell(settings: *const Settings, arena: Allocator, card: *std.ArrayList(device.Parameter), degrees: f64) Allocator.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const passes = @import("reader").passes;
const source = @import("source.zig");

/// The temperature nothing is below, in degrees Celsius: what kelvins count from.
pub const absolute_zero = -273.15;

/// What options say of values: the scale of a transistor's sizes, whether a
/// bin is chosen by the width of one finger, the two temperatures in degrees
/// Celsius, and what a source's defaults rest on.
pub const Settings = struct {
    scale: f64 = 1,
    /// Whether the width of a finger chooses a transistor's bin, or, where nobody says, the whole width.
    by_finger: ?bool = null,
    temperature: f64 = 27,
    nominal: f64 = 27,
    /// The least conductance of a junction, in siemens.
    gmin: f64 = 1e-12,
    /// The tolerances, for a model that asks: a diode's breakdown voltage is solved to the relative one.
    reltol: f64 = 1e-3,
    abstol: f64 = 1e-12,
    vntol: f64 = 1e-6,
    /// Siemens and farads from every node of the deck to ground.
    shunt: f64 = 0,
    shunt_farads: f64 = 0,
    clock: ?source.Clock = null,
    /// Whether an analysis asks for the circuit at rest beside its transient.
    rests: bool = true,
    /// Whether an analysis moves charges: a transient, a small signal, a noise, poles.
    moves: bool = false,
    /// Whether an analysis is a noise.
    noise: bool = false,
    /// Whether an analysis is a sensitivity.
    sensitivity: bool = false,
    /// Whether the elements need their names: for a sensitivity, a noise, or a `.save` of what is inside one.
    names: bool = false,
    /// What this pass puts in another value's place.
    overrides: []const passes.Override = &.{},
    /// Whether the transient starts from initial conditions (`uic`), which an element's `ic` is one of.
    starts: bool = false,

    /// Puts behind the values of `card`, a device at `degrees`, what a model may ask the simulator for, where that is
    /// another value than the engine's default: left unsaid, most cards have a value less to compare.
    pub fn tell(settings: *const Settings, arena: Allocator, card: *std.ArrayList(device.Parameter), degrees: f64) Allocator.Error!void {
        const surroundings = [_]struct { []const u8, f64, f64 }{
            .{ "$temperature", degrees - absolute_zero, 27 - absolute_zero },
            .{ "$tnom", settings.nominal, 27 },
            .{ "$gmin", settings.gmin, 1e-12 },
            .{ "$reltol", settings.reltol, 1e-3 },
            .{ "$abstol", settings.abstol, 1e-12 },
            .{ "$vntol", settings.vntol, 1e-6 },
        };
        for (surroundings) |value| {
            if (value[1] != value[2]) try card.append(arena, .{ .name = value[0], .value = value[1] });
        }
    }
};
