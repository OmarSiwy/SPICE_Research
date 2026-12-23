//! The device contract: a device's declarations in, the typed surface the
//! solver compiles against out. A device is one file. It reports its
//! physics per unknown of its own (terminals first, then internal unknowns)
//! and never sees a matrix index: `eval` returns the current leaving each
//! unknown's row, `q` one charge or flux per site, both generic over a
//! scalar family the host chooses, so residual, Jacobian and charge come
//! from one expression. This file holds what a device and its hosts share:
//! masks, the row and site types, the fused and the residual-only
//! evaluation, the noise call, and the order in which an evaluation's
//! outputs are staged. `validate.zig` checks a device against it.
//! Cites: build brief 4.4; VerA 0.23.0 `lib/contract.zig`, `lib/contract/`
//! and `docs/host/` (docs/PROVENANCE.md); docs/DEVICE_INTERFACE.md, which
//! states every difference from VerA as a request.
//!
//! Contents:
//! - `pub const Mask`, `pub const unknowns_max`, `pub const Family`: from `family.zig`.
//! - `pub const validate`: from `validate.zig`.
//! - `pub const Declaration = enum`: every optional declaration a device may make.
//! - `pub fn declares(comptime D: type, comptime declaration: Declaration) bool`
//! - `pub const Sign = enum(i8)`, `pub fn QStamp(comptime Unknown: type) type`
//! - `pub const SiteClass = enum(u8)`, `pub const Constant = struct`
//! - `pub fn NoiseGenerator(comptime Unknown: type) type`, `pub const NoiseKind = enum(u8)`
//! - `pub fn mask(comptime Unknown: type, comptime tags: anytype) Mask`
//! - `pub fn unknownCount(comptime D: type) comptime_int`, `pub fn allUnknowns(comptime D: type) Mask`
//! - `pub fn rowCount(comptime D: type) comptime_int`, `pub fn rowAt(comptime D: type, comptime position: usize) comptime_int`
//! - `pub fn siteCount(comptime D: type) comptime_int`, `pub fn generatorCount(comptime D: type) comptime_int`
//! - `pub fn constant(comptime D: type) Constant`
//! - `pub fn seeds(comptime D: type) Mask`, `pub fn dcPattern(comptime D: type, model: D.Model) [unknownCount(D)]Mask`
//! - `pub fn Lanes(comptime Row: type, comptime V: type) type`: `Row` with every field a `V`.
//! - `pub fn Probes(comptime D: type, comptime S: type) type`, `pub inline fn probes(...)`
//! - `pub fn Rows(comptime D: type, comptime S: type) type`, `pub inline fn rows(...)`
//! - `pub fn Sites(comptime D: type, comptime S: type) type`, `pub inline fn sites(...)`
//! - `pub fn EvalQ(comptime D: type, comptime S: type) type`, `pub inline fn evalQ(...)`
//! - `pub fn Residual(comptime D: type, comptime F: type) type`, `pub inline fn residual(...)`
//! - `pub inline fn noise(...)`, `pub inline fn noiseExponents(...)`: the density of every noise generator, and its exponent.
//! - `pub const Plane = enum(u8)`, `pub const Output = struct`, `pub const Mode = enum`
//! - `pub fn outputCount(comptime D: type, comptime mode: Mode) comptime_int`
//! - `pub fn outputs(comptime D: type, comptime mode: Mode) [outputCount(D, mode)]Output`
//! - `pub fn maskNames(comptime Unknown: type, comptime set: Mask) []const u8`

const std = @import("std");
const assert = std.debug.assert;
const family = @import("family.zig");
const validation = @import("validate.zig");

/// One bit per unknown of a device.
pub const Mask = family.Mask;
/// The most unknowns a device may declare.
pub const unknowns_max = family.unknowns_max;
/// The scalar family device bodies compute in (section 3 of docs/DEVICE_INTERFACE.md).
pub const Family = family.Family;
/// The compile-time check a device runs on itself.
pub const validate = validation.validate;

/// Every declaration a device may make beyond the required ones, by its
/// exact name. `validate` refuses any other public declaration, so a
/// misspelled hook is an error and not an ignored one. Each is described
/// in docs/DEVICE_INTERFACE.md section 2.
pub const Declaration = enum {
    q,
    q_pattern,
    q_stamps,
    evalQ,
    residual,
    site_classes,
    constant,
    class_inputs,
    noise_generators,
    noise,
    noise_exponents,
    ddx_reads,
    State,
    accept,
    breakpoint,
    crossing,
    min_response_delay,
    limit,
    limit_reads,
    limit_writes,
    batch_lead,
    region,
    q_unlatched,
    seeds,
    seed,
    dcPattern,
};

/// The direction a charge site's current enters a row with.
pub const Sign = enum(i8) { plus = 1, minus = -1 };

/// What a charge site stores, one entry of `site_classes` per site: the
/// structure an index check and a tearing solver cut along.
pub const SiteClass = enum(u8) {
    /// A charge that is a function of terminal voltages.
    capacitive,
    /// A flux that is a function of a branch flow.
    inductive,
    /// A capacitive charge on a terminal that carries no static current:
    /// removing its stamps leaves the device one-way from that terminal.
    gate,
};

/// The `constant` declaration: which Jacobians do not depend on the
/// unknowns, so the host stamps them once per step size and not per
/// iteration. A wrong promise freezes a Jacobian.
pub const Constant = struct {
    /// `d eval / d x` is the same at every `x`.
    g: bool = false,
    /// `d q / d x` is the same at every `x`.
    c: bool = false,
};

/// Which planes an evaluation fills.
pub const Mode = enum {
    /// Residual, charge and both Jacobians: a Newton evaluation.
    linearize,
    /// Residual and charge only, bit-identical to the same values of `linearize`.
    residual,
};

/// The plane one evaluation output belongs to.
pub const Plane = enum(u8) {
    /// The current leaving a row.
    f,
    /// `d f[row] / d x[column]`.
    g,
    /// The charge or flux of a site.
    q,
    /// `d q[site] / d x[column]`.
    c,
};

/// One output of an evaluation, as the host stages it. `row` is a row of
/// the device for `f` and `g` and a charge site for `q` and `c`; `column`
/// is the unknown differentiated by, and zero for `f` and `q`.
pub const Output = struct { plane: Plane, row: u8, column: u8 };

/// How a noise generator's density goes with frequency.
pub const NoiseKind = enum(u8) { white, flicker };

/// Whether device `D` makes the optional `declaration`.
pub fn declares(comptime D: type, comptime declaration: Declaration) bool {
    return @hasDecl(D, @tagName(declaration));
}

/// One entry of `q_stamps`: the time derivative of charge site `site`
/// enters row `row` with `sign`. Row `r` of the reactive residual is the
/// signed sum of the sites stamped on it.
pub fn QStamp(comptime Unknown: type) type {
    return struct { site: u8, row: Unknown, sign: Sign };
}

/// One entry of `noise_generators`: a noise source injected into row
/// `row` and, when `return_row` is set, drawn from that row. Its one-sided
/// density is the matching element of `noise`, in the square of the row's
/// unit per hertz: at every frequency for a white generator, at 1 Hz for a
/// flicker one, whose density at `f` is that over `f` to its exponent
/// (`noise_exponents`; one without the declaration).
pub fn NoiseGenerator(comptime Unknown: type) type {
    return struct { name: []const u8, row: Unknown, return_row: ?Unknown = null, kind: NoiseKind = .white };
}

/// The mask with the bit of every tag in `tags` set: `mask(Unknown, .{ .d, .s })`.
pub fn mask(comptime Unknown: type, comptime tags: anytype) Mask {
    var set: Mask = 0;
    for (tags) |tag| set |= @as(Mask, 1) << @backingInt(@as(Unknown, tag));
    return set;
}

/// How many unknowns device `D` declares.
pub fn unknownCount(comptime D: type) comptime_int {
    return @typeInfo(D.Unknown).@"enum".field_names.len;
}

/// The mask of every unknown of `D`.
pub fn allUnknowns(comptime D: type) Mask {
    const count = unknownCount(D);
    return if (count == unknowns_max) ~@as(Mask, 0) else (@as(Mask, 1) << count) - 1;
}

/// How many rows `D.eval` writes: the set bits of `jac_rows`.
pub fn rowCount(comptime D: type) comptime_int {
    return @popCount(@as(Mask, D.jac_rows));
}

/// The unknown whose row is the `position`-th one `D.eval` writes.
/// Asserts that `position < rowCount(D)`.
pub fn rowAt(comptime D: type, comptime position: usize) comptime_int {
    assert(position < rowCount(D));
    var rest: Mask = D.jac_rows;
    for (0..position) |_| rest &= rest - 1;
    return @ctz(rest);
}

/// How many charge sites `D` declares; zero for a static device.
pub fn siteCount(comptime D: type) comptime_int {
    return if (declares(D, .q_pattern)) D.q_pattern.len else 0;
}

/// How many noise generators `D` declares.
pub fn generatorCount(comptime D: type) comptime_int {
    return if (declares(D, .noise_generators)) D.noise_generators.len else 0;
}

/// The device's `constant` declaration; nothing constant when it makes none.
pub fn constant(comptime D: type) Constant {
    return if (comptime declares(D, .constant)) D.constant else .{};
}

/// The unknowns `D`'s cold start sets (its `seeds`), none when it declares none.
pub fn seeds(comptime D: type) Mask {
    return if (comptime declares(D, .seeds)) D.seeds else 0;
}

/// Per row, the unknowns `D`'s current depends on at DC under card
/// `model`: its `dcPattern`, or `jac_pattern` when it declares none. A row
/// outside `jac_rows` depends on nothing.
pub fn dcPattern(comptime D: type, model: D.Model) [unknownCount(D)]Mask {
    var pattern: [unknownCount(D)]Mask = if (comptime declares(D, .dcPattern)) D.dcPattern(model) else D.jac_pattern;
    for (&pattern, 0..) |*row, unknown| {
        if (D.jac_rows & (@as(Mask, 1) << @intCast(unknown)) == 0) row.* = 0;
        assert(row.* & ~D.jac_pattern[unknown] == 0);
    }
    return pattern;
}

/// `Row` with every field retyped to `V`: one lane bundle of an instance
/// (`V` a lane value) or its columns (`V` a slice).
pub fn Lanes(comptime Row: type, comptime V: type) type {
    const info = @typeInfo(Row).@"struct";
    const types: [info.field_names.len]type = @splat(V);
    return @Struct(.auto, null, info.field_names, &types, &@splat(.{}));
}

/// Every unknown of `D` probed in family `S`: one field per tag of
/// `D.Unknown`, depending on that unknown alone.
pub fn Probes(comptime D: type, comptime S: type) type {
    const names = @typeInfo(D.Unknown).@"enum".field_names;
    var types: [names.len]type = undefined;
    for (&types, 0..) |*Probe, unknown| Probe.* = S.Of(@as(Mask, 1) << unknown);
    return @Struct(.auto, null, names, &types, &@splat(.{}));
}

/// The unknowns `x` of one evaluation as values of `S`, each carrying its
/// own derivative: the first line of a device body.
pub inline fn probes(comptime D: type, comptime S: type, x: [unknownCount(D)]S.V) Probes(D, S) {
    var result: Probes(D, S) = undefined;
    inline for (@typeInfo(D.Unknown).@"enum".field_names, 0..) |name, unknown| {
        @field(result, name) = S.probe(unknown, x[unknown]);
    }
    return result;
}

/// What `D.eval` returns: one value per row of `jac_rows`, ascending, each
/// depending on exactly the unknowns `jac_pattern` gives its row.
pub fn Rows(comptime D: type, comptime S: type) type {
    var types: [rowCount(D)]type = undefined;
    for (&types, 0..) |*Row, position| Row.* = S.Of(D.jac_pattern[rowAt(D, position)]);
    return @Tuple(&types);
}

/// Builds `Rows(D, S)` from rows named by unknown, `.{ .d = id, .s = id.neg() }`.
/// A compile error names the device and the row when a row of `jac_rows`
/// is missing, a row outside it is given, or a row's dependency set is
/// not the one `jac_pattern` declares.
pub inline fn rows(comptime D: type, comptime S: type, given: anytype) Rows(D, S) {
    const Given = @TypeOf(given);
    comptime for (@typeInfo(Given).@"struct".field_names) |name| {
        if (!@hasField(D.Unknown, name) or D.jac_rows & mask(D.Unknown, .{@field(D.Unknown, name)}) == 0)
            @compileError("device '" ++ D.name ++ "': row '" ++ name ++ "' is returned by eval but is not in jac_rows");
    };
    var result: Rows(D, S) = undefined;
    inline for (0..rowCount(D)) |position| {
        const name = comptime @typeInfo(D.Unknown).@"enum".field_names[rowAt(D, position)];
        if (!@hasField(Given, name))
            @compileError("device '" ++ D.name ++ "': row '" ++ name ++ "' is in jac_rows but eval does not return it");
        result[position] = checked(D, "row '" ++ name ++ "'", "jac_pattern", @TypeOf(result[position]), @field(given, name));
    }
    return result;
}

/// What `D.q` returns: one charge or flux per site, each depending on
/// exactly the unknowns `q_pattern` gives its site.
pub fn Sites(comptime D: type, comptime S: type) type {
    var types: [siteCount(D)]type = undefined;
    for (&types, 0..) |*Site, site| Site.* = S.Of(D.q_pattern[site]);
    return @Tuple(&types);
}

/// Builds `Sites(D, S)` from a tuple of charges in site order. A compile
/// error names the device and the site on a wrong count or dependency set.
pub inline fn sites(comptime D: type, comptime S: type, given: anytype) Sites(D, S) {
    if (given.len != siteCount(D)) @compileError(std.fmt.comptimePrint(
        "device '{s}': q returns {d} charges, q_pattern declares {d} sites",
        .{ D.name, given.len, siteCount(D) },
    ));
    var result: Sites(D, S) = undefined;
    inline for (0..siteCount(D)) |site| {
        const what = std.fmt.comptimePrint("charge site {d}", .{site});
        result[site] = checked(D, what, "q_pattern", @TypeOf(result[site]), given[site]);
    }
    return result;
}

/// The result of one fused evaluation: the rows of `eval` and the sites of `q`.
pub fn EvalQ(comptime D: type, comptime S: type) type {
    return struct { f: Rows(D, S), q: Sites(D, S) };
}

/// Rows and charges of `D` at `x` from one pass: the device's own `evalQ`
/// when it declares one, else its `eval` and `q`. Pure: the result depends
/// on the arguments alone.
pub inline fn evalQ(
    comptime D: type,
    comptime S: type,
    x: [unknownCount(D)]S.V,
    model: D.Model,
    instance: Lanes(D.Instance, S.V),
) EvalQ(D, S) {
    if (comptime declares(D, .evalQ)) return D.evalQ(S, x, model, instance);
    return .{
        .f = D.eval(S, x, model, instance),
        .q = if (comptime declares(D, .q)) D.q(S, x, model, instance) else .{},
    };
}

/// The values of one residual-only evaluation: `f` per row of `jac_rows`
/// and `q` per site, with no derivative.
pub fn Residual(comptime D: type, comptime F: type) type {
    return struct { f: [rowCount(D)]F.V, q: [siteCount(D)]F.V };
}

/// Residual and charge of `D` at `x` without a Jacobian: the device's own
/// `residual` when it declares one, else `evalQ` in the family that
/// carries the derivatives `ddx_reads` names and no other. Either way every
/// value is bit-identical to the same value of the full evaluation, since
/// a value never reads a lane its family drops.
pub inline fn residual(
    comptime D: type,
    comptime F: type,
    x: [unknownCount(D)]F.V,
    model: D.Model,
    instance: Lanes(D.Instance, F.V),
) Residual(D, F) {
    if (comptime declares(D, .residual)) return D.residual(F, x, model, instance);
    const both = evalQ(D, Family(F, ddxReads(D)), x, model, instance);
    var result: Residual(D, F) = undefined;
    inline for (0..rowCount(D)) |position| result.f[position] = both.f[position].val();
    inline for (0..siteCount(D)) |site| result.q[site] = both.q[site].val();
    return result;
}

/// The one-sided density of every noise generator of `D` at `x`, in
/// `noise_generators` order. Evaluated in the family that carries the
/// derivatives `ddx_reads` names and no other.
pub inline fn noise(
    comptime D: type,
    comptime F: type,
    x: [unknownCount(D)]F.V,
    model: D.Model,
    instance: Lanes(D.Instance, F.V),
) [generatorCount(D)]F.V {
    return D.noise(Family(F, ddxReads(D)), x, model, instance);
}

/// The exponent of every noise generator of `D`, in `noise_generators` order:
/// zero for a white one; for a flicker one what `noise_exponents` gives, or one.
pub inline fn noiseExponents(
    comptime D: type,
    comptime F: type,
    model: D.Model,
    instance: Lanes(D.Instance, F.V),
) [generatorCount(D)]F.V {
    var exponents: [generatorCount(D)]F.V = if (comptime declares(D, .noise_exponents)) D.noise_exponents(F, model, instance) else @splat(F.splat(1));
    if (comptime declares(D, .noise_generators)) inline for (&exponents, D.noise_generators) |*exponent, generator| {
        if (generator.kind == .white) exponent.* = F.splat(0);
    };
    return exponents;
}

/// How many outputs one evaluation of `D` in `mode` stages.
pub fn outputCount(comptime D: type, comptime mode: Mode) comptime_int {
    var count = rowCount(D) + siteCount(D);
    if (mode == .residual) return count;
    for (0..rowCount(D)) |position| count += @popCount(@as(Mask, D.jac_pattern[rowAt(D, position)]));
    for (0..siteCount(D)) |site| count += @popCount(@as(Mask, D.q_pattern[site]));
    return count;
}

/// The outputs of one evaluation of `D` in `mode`, in staging order: `f`
/// per row, then (in `linearize`) `g` per row and column, then `q` per
/// site, then `c` per site and column; rows, sites and columns ascending.
pub fn outputs(comptime D: type, comptime mode: Mode) [outputCount(D, mode)]Output {
    return comptime list: {
        var list: [outputCount(D, mode)]Output = undefined;
        var next: usize = 0;
        for (0..rowCount(D)) |position| {
            list[next] = .{ .plane = .f, .row = rowAt(D, position), .column = 0 };
            next += 1;
        }
        if (mode == .linearize) for (0..rowCount(D)) |position| {
            const row = rowAt(D, position);
            next = appendLanes(&list, next, .g, row, D.jac_pattern[row]);
        };
        for (0..siteCount(D)) |site| {
            list[next] = .{ .plane = .q, .row = @intCast(site), .column = 0 };
            next += 1;
        }
        if (mode == .linearize) for (0..siteCount(D)) |site| {
            next = appendLanes(&list, next, .c, @intCast(site), D.q_pattern[site]);
        };
        assert(next == list.len);
        break :list list;
    };
}

/// The tags of `Unknown` in `set`, as `{d, g, s}`, for messages.
pub fn maskNames(comptime Unknown: type, comptime set: Mask) []const u8 {
    var text: []const u8 = "{";
    var first = true;
    for (@typeInfo(Unknown).@"enum".field_names, 0..) |name, unknown| {
        if (set & (@as(Mask, 1) << unknown) == 0) continue;
        text = text ++ (if (first) "" else ", ") ++ name;
        first = false;
    }
    return text ++ "}";
}

// ---- private ----

/// The unknowns whose derivative a device body reads as a value: its
/// `ddx_reads`, or none.
fn ddxReads(comptime D: type) Mask {
    return if (declares(D, .ddx_reads)) D.ddx_reads else 0;
}

/// `value` as a `Declared`, which it must already be: a compile error
/// names `what` when its dependency set is not the declared one.
inline fn checked(
    comptime D: type,
    comptime what: []const u8,
    comptime pattern_name: []const u8,
    comptime Declared: type,
    value: anytype,
) Declared {
    if (@TypeOf(value) != Declared) @compileError("device '" ++ D.name ++ "': " ++ what ++ " depends on " ++
        maskNames(D.Unknown, @TypeOf(value).mask) ++ ", but " ++ pattern_name ++ " declares " ++
        maskNames(D.Unknown, Declared.mask));
    return value;
}

/// Appends one output per set bit of `columns`, ascending, and returns the next free index.
fn appendLanes(list: []Output, first: usize, plane: Plane, row: u8, columns: Mask) usize {
    var next = first;
    var rest = columns;
    while (rest != 0) : (rest &= rest - 1) {
        list[next] = .{ .plane = plane, .row = row, .column = @ctz(rest) };
        next += 1;
    }
    assert(next == first + @popCount(columns));
    return next;
}

comptime {
    assert(@sizeOf(Output) == 3);
}
