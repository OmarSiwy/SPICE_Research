//! The parameters of a circuit's ports: one small-signal run a port in, each
//! with a volt behind that port's impedance and nothing behind the others';
//! the scattering, admittance and impedance parameters out, for any number of
//! ports of any impedance. A port is a source with an impedance in series, so
//! what comes back is read off the voltages at the ports:
//! `S_ij = 2 V_i sqrt(Z_j / Z_i) - (i = j)`. The other two follow from `S`,
//! and where one is none (two ports joined by a resistor have no `Z`), its
//! numbers are not finite.
//! Cites: ngspice 47 `spicelib/analysis/cktspdum.c` (the columns and their
//! order), `span.c`; K. Kurokawa, "Power waves and the scattering matrix",
//! IEEE Trans. MTT 13 (1965), 194-202.
//!
//! Contents:
//! - `pub const Port = struct`: a port of the circuit.
//! - `pub const Network = struct`: an `.sp`'s table as a file of S-parameters takes it.
//!     - `pub fn plot(network: *const Network, arena: Allocator, title: []const u8) Allocator.Error!output.Plot`
//! - `pub fn before(_: void, a: Port, b: Port) bool`
//! - `pub fn withParameters(arena: Allocator, ports: []const Port, drives: []const core.Result, named: core.Result) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const output = @import("output");
const Result = core.Result;

/// A port: its number on the card, the row of its source, its two nodes and its impedance in ohms.
pub const Port = struct { number: u32, source: u32, plus: core.circuit.NodeId, minus: core.circuit.NodeId, ohms: f64 };

/// What a file of S-parameters alone takes (Touchstone, CITI): the whole table of an `.sp`, whatever the deck saves of it, and
/// its ports' impedances in ohms.
pub const Network = struct {
    table: Result,
    ohms: []const f64,

    /// The frequency and every `S(into,from)`, row by row, as `output` wants them, in `arena`.
    pub fn plot(network: *const Network, arena: Allocator, title: []const u8) Allocator.Error!output.Plot {
        const count = network.ohms.len;
        const stride = network.table.varnames.len;
        const first = stride - 3 * count * count;
        assert(count > 0 and first > 0);
        const varnames = try arena.alloc([]const u8, 1 + count * count);
        varnames[0] = "frequency";
        for (varnames[1..], 0..) |*name, at| name.* = try arena.print("S({d},{d})", .{ at / count + 1, at % count + 1 });
        const data = try arena.alloc(f64, 2 * varnames.len * network.table.npoints);
        for (0..network.table.npoints) |point| {
            const from = network.table.data[2 * stride * point ..][0 .. 2 * stride];
            const into = data[2 * varnames.len * point ..][0 .. 2 * varnames.len];
            into[0..2].* = from[0..2].*;
            @memcpy(into[2..], from[2 * first ..][0 .. 2 * count * count]);
        }
        return .{ .title = title, .z0 = network.ohms, .result = .{ .plotname = network.table.plotname, .varnames = varnames, .is_complex = true, .npoints = network.table.npoints, .data = data } };
    }
};

const Complex = std.math.Complex(f64);

/// By number.
pub fn before(_: void, a: Port, b: Port) bool {
    return a.number < b.number;
}

/// `named`, the run of the last port's drive under the deck's names, and
/// behind its columns the parameters of `ports`, whose runs `drives` are, in
/// their order. In `arena`.
pub fn withParameters(arena: Allocator, ports: []const Port, drives: []const Result, named: Result) Allocator.Error!Result {
    assert(ports.len > 0 and ports.len == drives.len);
    const count = ports.len;
    const stride = named.varnames.len;
    const varnames = try arena.alloc([]const u8, stride + 3 * count * count);
    @memcpy(varnames[0..stride], named.varnames);
    var column = stride;
    for ("syz") |letter| for (1..count + 1) |into| for (1..count + 1) |from| {
        varnames[column] = try arena.print("{c}_{d}_{d}", .{ letter, into, from });
        column += 1;
    };
    assert(column == varnames.len);

    var points = named.npoints;
    for (drives) |drive| points = @min(points, drive.npoints);
    const data = try arena.alloc(f64, 2 * points * varnames.len);
    // `S`, and the two matrices of a solve, which it destroys.
    const work = try arena.alloc(Complex, 3 * count * count);
    const s, const left, const right = .{ work[0 .. count * count], work[count * count ..][0 .. count * count], work[2 * count * count ..] };
    for (0..points) |point| {
        const row = data[2 * point * varnames.len ..][0 .. 2 * varnames.len];
        @memcpy(row[0 .. 2 * stride], named.data[2 * point * stride ..][0 .. 2 * stride]);
        for (ports, 0..) |into, i| for (ports, drives, 0..) |from, drive, j| {
            const volts = across(drive, point, into);
            const scale = 2 * @sqrt(from.ohms / into.ohms);
            s[i * count + j] = .init(volts.re * scale - @as(f64, if (i == j) 1 else 0), volts.im * scale);
        };
        // y = (1 + s)^-1 (1 - s) and z = (1 - s)^-1 (1 + s), each over the ports' impedances.
        const y = row[2 * (stride + count * count) ..];
        const z = row[2 * (stride + 2 * count * count) ..];
        for ([_]f64{ -1, 1 }, [_][]f64{ y, z }) |sign, into| {
            for (left, right, s, 0..) |*a, *b, value, at| {
                const one: f64 = if (at % (count + 1) == 0) 1 else 0;
                a.* = .init(one - sign * value.re, -sign * value.im);
                b.* = .init(one + sign * value.re, sign * value.im);
            }
            solve(count, left, right);
            for (right, 0..) |value, at| {
                const root = @sqrt(ports[at / count].ohms * ports[at % count].ohms);
                const scale = if (sign < 0) 1 / root else root;
                into[2 * at ..][0..2].* = .{ value.re * scale, value.im * scale };
            }
        }
        for (s, 0..) |value, at| row[2 * (stride + at) ..][0..2].* = .{ value.re, value.im };
    }
    return .{ .plotname = "SP Analysis", .varnames = varnames, .is_complex = true, .npoints = points, .data = data };
}

// ---- private ----

/// The voltage across `port` at `point` of `drive`, a small-signal run: the frequency, then every unknown.
fn across(drive: Result, point: usize, port: Port) Complex {
    var volts: Complex = .init(0, 0);
    for ([_]core.circuit.NodeId{ port.plus, port.minus }, [_]f64{ 1, -1 }) |node, sign| {
        if (node == core.circuit.ground) continue;
        const value = drive.data[2 * (point * drive.varnames.len + 1 + node.index()) ..][0..2];
        volts = volts.add(.init(sign * value[0], sign * value[1]));
    }
    return volts;
}

/// Puts the solution `x` of `a x = b` in `b`'s place, both of `count` rows and columns, by elimination with the
/// greatest pivot of a column. What a singular `a` leaves is not finite.
fn solve(count: usize, a: []Complex, b: []Complex) void {
    assert(a.len == count * count and b.len == a.len);
    for (0..count) |column| {
        var pivot = column;
        for (column + 1..count) |row| if (a[row * count + column].magnitude() > a[pivot * count + column].magnitude()) {
            pivot = row;
        };
        if (pivot != column) for ([_][]Complex{ a, b }) |matrix| for (0..count) |at| {
            std.mem.swap(Complex, &matrix[pivot * count + at], &matrix[column * count + at]);
        };
        const inverse = a[column * count + column].reciprocal();
        for ([_][]Complex{ a, b }) |matrix| for (matrix[column * count ..][0..count]) |*value| {
            value.* = value.mul(inverse);
        };
        for (0..count) |row| {
            const factor = a[row * count + column];
            if (row == column) continue;
            for ([_][]Complex{ a, b }) |matrix| for (0..count) |at| {
                matrix[row * count + at] = matrix[row * count + at].sub(factor.mul(matrix[column * count + at]));
            };
        }
    }
}
