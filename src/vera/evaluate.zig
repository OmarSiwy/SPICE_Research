//! The chunk entries of a generated device: one chunk of a batch's columns
//! in (`abi.Chunk`); per element, one instance at one lane, VerA's own
//! entry point at that point out, written to the chunk's output columns.
//! `linearize` and `residual` run `evalQ` (or `eval`) in VerA's reference
//! family with the card's collapse applied, and write the layout's outputs
//! in staging order times `$mfactor`; `seed` gives VerA's cold-start point;
//! `limit` runs VerA's `limit`; `accept`
//! runs `updateState` then `stateCtl(.commit)`; `noise` gives the white
//! generators' densities; `inside` VerA's operating-point variables. Every element is evaluated alone, so a chunk's
//! bytes do not depend on where the core cut the batch.
//! Cites: VerA 0.23.0 `lib/contract.zig`, `docs/host/device.md` and
//! `state.md` (the call order); LRM 6.3.6 (`$mfactor`, which VerA leaves
//! to its host); docs/DECISIONS.md M5 to M10 and ML2.
//!
//! Contents:
//! - `pub fn Evaluation(comptime V: type) type`: the chunk entries of device `V`.
//!     - `pub fn linearize(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn residual(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn seed(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn limit(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn accept(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn noise(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn inside(model: *const V.Model, chunk: *const abi.Chunk) void`
//! - `pub fn instanceOf(comptime V: type, values: *const [Tables(V).value_count]f64) V.Instance`: VerA's instance at the core's values.
//! - `pub fn multiplier(comptime V: type, instance: V.Instance) f64`: the instance's `$mfactor`.
//! - `pub fn densities(comptime V: type, x: [Tables(V).unknown_count]f64, model: *const V.Model, instance: V.Instance, outputs: [*]const [*]f64, element: usize) void`: every noise generator's density and exponent.

const std = @import("std");
const assert = std.debug.assert;
const vera = @import("contract");
const abi = @import("vera_abi");
const tables = @import("tables.zig");
const Tables = tables.Tables;
const bits = tables.bits;

/// VerA's DC operating point: every evaluation's `SimState` (docs/DECISIONS.md M6).
const sim: vera.SimState = .{};
/// A density's: a model may take its slopes in a noise analysis alone (BSIM4's `tnoimod` 1 does).
const noise_sim: vera.SimState = .{ .kind = .noise };

/// Elements an evaluation holds before it writes them: sixteen `f64` fill
/// two cache lines of each output column (eight measured 4% slower on
/// BSIM4, thirty-two 3 to 16%: research/bottlenecks/logs/eval_*).
const block = 16;

/// The chunk entries of device `V`.
pub fn Evaluation(comptime V: type) type {
    const T = Tables(V);
    const n = T.unknown_count;
    const deriv_reads: u64 = if (@hasDecl(V, "deriv_reads")) V.deriv_reads else T.all;
    const ddx_reads: u64 = if (@hasDecl(V, "ddx_reads")) V.ddx_reads else T.all;
    return struct {
        /// VerA's reference family with a lane per unknown the body
        /// differentiates by, the card's collapse applied by the circuit.
        const Full = vera.RefFamily(f64, &laneTable(n, deriv_reads), .{ .collapse_applied = true });
        /// The same with only the lanes `ddx` reads: values bit-equal to `Full`'s.
        const Plain = vera.RefFamily(f64, &laneTable(n, ddx_reads), .{ .collapse_applied = true });
        /// No lane: the hooks that read values only. A `ddx` is 0 here without a word.
        const Bare = vera.RefFamily(f64, &laneTable(n, 0), .{ .collapse_applied = true });

        /// Inputs: unknowns, instance fields, state. Outputs: the layout's
        /// outputs, values and partials.
        pub fn linearize(chunk: *const abi.Chunk) callconv(.c) void {
            evaluate(true, chunk);
        }

        /// As `linearize`, the `f` and `q` outputs only, in the family that
        /// carries the `ddx` lanes alone: bit for bit `linearize`'s values.
        pub fn residual(chunk: *const abi.Chunk) callconv(.c) void {
            evaluate(false, chunk);
        }

        /// Inputs: the instance fields. Outputs: VerA's cold-start point
        /// (SPICE `MODEINITJCT`), one column per unknown, written for the
        /// unknowns of `seed_writes` and left alone elsewhere.
        pub fn seed(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.seed_writes == 0) return;
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                var values: [T.value_count]f64 = undefined;
                for (values[0..T.instance_fields.len], chunk.inputs[0..T.instance_fields.len]) |*value, column| value.* = column[element];
                inline for (values[T.instance_fields.len..], T.state_fields) |*value, field| value.* = defaultOf(field);
                const point = V.seed(Bare, model, &instanceOf(V, &values), sim);
                inline for (comptime tables.bits(T.seed_writes)) |unknown| chunk.outputs[unknown][element] = point[unknown].?;
            }
        }

        /// Inputs: the unknowns at the iterate, at the previous point, then
        /// the instance fields. Outputs: VerA's limited point, one column
        /// per unknown. VerA's starting state stands in for the state, which
        /// the contract does not pass to `limit`.
        pub fn limit(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime !@hasDecl(V, "limit")) unreachable;
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                var values: [T.value_count]f64 = undefined;
                for (values[0..T.instance_fields.len], chunk.inputs[2 * n ..][0..T.instance_fields.len]) |*value, column| value.* = column[element];
                inline for (values[T.instance_fields.len..], T.state_fields) |*value, field| value.* = defaultOf(field);
                const result = V.limit(Bare, model, &instanceOf(V, &values), pointAt(chunk.inputs, element), pointAt(chunk.inputs + n, element), sim);
                for (chunk.outputs[0..n], result.x) |column, value| column[element] = value;
            }
        }

        /// Inputs: unknowns, instance fields, state. Outputs: the state
        /// `updateState` and `stateCtl(.commit)` leave, one column per state
        /// field; NaN where `updateState` asks to reject, which no caller can act on (V12).
        pub fn accept(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.state_fields.len == 0) return;
            @setEvalBranchQuota(100_000);
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                const values = valuesAt(chunk.inputs + n, element);
                var instance = instanceOf(V, &values);
                var staged: V.State = .{};
                inline for (T.state_fields, T.instance_fields.len..) |field, k| if (comptime std.mem.startsWith(u8, field, "staged__")) {
                    const own = field["staged__".len..];
                    @field(staged, own) = tables.fromWord(@FieldType(V.State, own), values[k]);
                };
                const moved = V.updateState(Bare, model, &instance, pointAt(chunk.inputs, element), &staged, sim);
                _ = V.stateCtl(model, &instance, &staged, .commit);
                inline for (T.state_fields, 0..) |field, k| {
                    const value = if (comptime std.mem.startsWith(u8, field, "staged__")) @field(staged, field["staged__".len..]) else @field(instance, field);
                    chunk.outputs[k][element] = if (moved == .ok) tables.toWord(value) else std.math.nan(f64);
                }
            }
        }

        /// Inputs: unknowns, instance fields, state. Outputs: per mapped
        /// generator its density times `$mfactor`, then per generator its
        /// exponent (`density`; docs/DECISIONS.md M10, NO2).
        pub fn noise(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.generator_list.len == 0) return;
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                const values = valuesAt(chunk.inputs + n, element);
                densities(V, pointAt(chunk.inputs, element), model, instanceOf(V, &values), chunk.outputs, element);
            }
        }

        /// Inputs: unknowns, instance fields, state. Outputs: VerA's
        /// operating-point variables that have a unit, those that add up over
        /// devices side by side times `$mfactor` (`tables.insideOf`), of the
        /// device with the card `model`. With every lane: a model's own `gm`
        /// is a slope of its current.
        pub fn inside(model: *const V.Model, chunk: *const abi.Chunk) void {
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                const values = valuesAt(chunk.inputs + n, element);
                const instance = instanceOf(V, &values);
                const given = V.opVars(Full, pointAt(chunk.inputs, element), model, &instance, sim);
                inline for (comptime tables.insideOf(V), 0..) |one, k| {
                    chunk.outputs[k][element] = if (one.adds_up) multiplier(V, instance) * given[one.variable] else given[one.variable];
                }
            }
        }

        // ---- private ----

        /// The outputs of one mode: all of them with `full`, else the `f` and `q` ones.
        fn outputsOf(comptime full: bool) []const abi.Output {
            if (full) return &T.outputs;
            var list: []const abi.Output = &.{};
            for (T.outputs) |output| {
                if (output.plane == .f or output.plane == .q) list = list ++ .{output};
            }
            assert(list.len == T.residual_count);
            return list;
        }

        /// Evaluates `block` elements at a time into one row each, then
        /// writes each output's `block` values side by side: one store
        /// stream per output and block rather than per element. On BSIM4's
        /// 142 outputs the per-element streams were about a third of the
        /// entry's time.
        fn evaluate(comptime full: bool, chunk: *const abi.Chunk) void {
            @setEvalBranchQuota(1_000_000);
            const S = if (full) Full else Plain;
            const outputs = comptime outputsOf(full);
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            var rows: [block][outputs.len]f64 = undefined;
            var first = chunk.first;
            while (first < chunk.end) : (first += block) {
                const count = @min(block, chunk.end - first);
                for (rows[0..count], first..) |*row, element| {
                    const x = pointAt(chunk.inputs, element);
                    const values = valuesAt(chunk.inputs + n, element);
                    var instance = instanceOf(V, &values);
                    const both = if (@hasDecl(V, "evalQ")) V.evalQ(S, &x, model, &instance, sim) else .{ .res = V.eval(S, &x, model, &instance, sim), .q = .{} };
                    // A `$fatal` or `$error` of the model's: it returns zeros from then on, and no solve may take those.
                    const m = if (@hasField(V.Instance, "vera_status__") and instance.vera_status__ != 0) std.math.nan(f64) else multiplier(V, instance);
                    inline for (outputs, 0..) |output, index| {
                        row[index] = m * switch (output.plane) {
                            .f => both.res[output.row].val(),
                            .g => partial(model, both.res[output.row], output.row, output.column),
                            .q => both.q[output.row].val(),
                            .c => if (comptime deriv_reads & (@as(u64, 1) << output.column) != 0) both.q[output.row].ddxAt(output.column) else 0,
                        };
                    }
                    if (full) if (chunk.iterate) |iterate| carry(row, &x, iterate, element);
                }
                var stored: usize = 0;
                for (0..outputs.len) |index| {
                    const at = if (chunk.places) |places| places[index] else index;
                    const values = chunk.outputs[at][first..][0..count];
                    assert(at <= stored);
                    if (at == stored) {
                        for (values, rows[0..count]) |*value, *row| value.* = row[index];
                        stored += 1;
                    } else for (values, rows[0..count]) |*value, *row| value.* += row[index];
                }
            }
        }

        /// The currents of `row` carried from the point `x` to `iterate`
        /// along its conductances, each row's terms in ascending column
        /// order after its own current (`kernel.limit.Shift`'s arithmetic).
        fn carry(row: *[T.outputs.len]f64, x: *const [n]f64, iterate: [*]const [*]const f64, element: usize) void {
            // Every output looks for its row's current: PSP103 with self-heating asks more of the compiler than its default.
            @setEvalBranchQuota(100_000);
            inline for (T.outputs, 0..) |output, index| {
                if (comptime output.plane != .g) continue;
                const at = comptime for (T.outputs[0..T.row_count], 0..) |current, position| {
                    if (current.row == output.row) break position;
                } else unreachable;
                row[at] += row[index] * (iterate[output.column][element] - x[output.column]);
            }
        }

        /// `d row / d column`: VerA's lane where the body differentiates by
        /// the column, else its constant partial where the card applies it.
        fn partial(model: *const V.Model, value: anytype, comptime row: usize, comptime column: usize) f64 {
            if (comptime deriv_reads & (@as(u64, 1) << column) != 0) return value.ddxAt(column);
            var sum: f64 = 0;
            inline for (comptime tables.constants(V)) |entry| {
                if (comptime @backingInt(entry.row) == row and @backingInt(entry.col) == column) {
                    if (vera.jacConstApplies(V, entry, model, true)) sum += entry.g;
                }
            }
            return sum;
        }

        fn modelOf(card: [*]const f64) *const V.Model {
            return @ptrCast(@alignCast(card));
        }

        /// The unknowns of `element`, from the first `n` columns of `columns`.
        fn pointAt(columns: [*]const [*]const f64, element: usize) [n]f64 {
            var point: [n]f64 = undefined;
            for (&point, columns[0..n]) |*value, column| value.* = column[element];
            return point;
        }

        /// The instance and state values of `element`, from the columns that follow its unknowns.
        fn valuesAt(columns: [*]const [*]const f64, element: usize) [T.value_count]f64 {
            var values: [T.value_count]f64 = undefined;
            for (&values, columns[0..T.value_count]) |*value, column| value.* = column[element];
            return values;
        }

        fn defaultOf(comptime field: []const u8) f64 {
            if (comptime std.mem.startsWith(u8, field, "staged__")) return tables.toWord(@field(V.State{}, field["staged__".len..]));
            return tables.toWord(@field(V.Instance{}, field));
        }
    };
}

/// VerA's instance at the core's instance and state values: the instance
/// fields, then every remembered `Instance` field (a `staged__` value is
/// `State`'s, which only `accept` reads).
pub fn instanceOf(comptime V: type, values: *const [Tables(V).value_count]f64) V.Instance {
    @setEvalBranchQuota(100_000);
    const T = Tables(V);
    var instance: V.Instance = .{};
    inline for (T.instance_fields, 0..) |field, k| @field(instance, field) = values[k];
    inline for (T.state_fields, T.instance_fields.len..) |field, k| {
        if (comptime !std.mem.startsWith(u8, field, "staged__")) @field(instance, field) = tables.fromWord(@FieldType(V.Instance, field), values[k]);
    }
    return instance;
}

/// The instance's `$mfactor`, or one for a device without it.
pub fn multiplier(comptime V: type, instance: V.Instance) f64 {
    return if (@hasField(V.Instance, "mfactor")) instance.mfactor else 1;
}

/// Writes the density and the exponent of every generator of one device at
/// `x` into its columns, for the device's entry and its kernels' alike. A
/// density that reads a slope has its lane: without one a `ddx` is 0, and
/// nothing says so.
pub fn densities(comptime V: type, x: [Tables(V).unknown_count]f64, model: *const V.Model, instance: V.Instance, outputs: [*]const [*]f64, element: usize) void {
    const T = Tables(V);
    const reads: u64 = if (@hasDecl(V, "noise_ddx_reads")) V.noise_ddx_reads else if (@hasDecl(V, "ddx_reads")) V.ddx_reads else T.all;
    const Slopes = vera.RefFamily(f64, &laneTable(T.unknown_count, reads), .{ .collapse_applied = true });
    const terms = V.noisePsd(Slopes, x, model, &instance, noise_sim);
    inline for (T.generator_list, 0..) |index, k| {
        const given = density(V, instance, V.noise_gens[index].kind == .flicker, terms[index]);
        // Rows of one source add as amplitudes, and a root of the density has no sign but this.
        outputs[k][element] = if (comptime T.shared(index)) std.math.copysign(given.density, terms[index].coeff) else given.density;
        outputs[T.generator_list.len + k][element] = given.exponent;
    }
}

// ---- private ----

/// One generator's density, `coeff^2` times its power times the multiplier,
/// at 1 Hz for a flicker one, and its exponent. A flicker power may be
/// negative, which is the sign of its contribution (LRM 4.6.4.2) and not of a
/// density. NaN for a correlated term, or one of both shapes (M10, NO2).
fn density(comptime V: type, instance: V.Instance, is_flicker: bool, term: vera.PsdTerm) struct { density: f64, exponent: f64 } {
    const scale = multiplier(V, instance) * term.coeff * term.coeff;
    const held = term.corr_with == null and (if (is_flicker) term.white else term.flicker) == 0;
    const power = if (!held) std.math.nan(f64) else if (is_flicker) @abs(term.flicker) else term.white;
    // A source whose statement did not run is silent, whatever its power is without what the statement asks for.
    return .{ .density = if (term.coeff == 0) 0 else scale * power, .exponent = if (is_flicker) term.ef else 0 };
}

/// A `RefFamily` lane table over `n` unknowns: unknown `u` carried as lane
/// `u` when `carried` holds it.
fn laneTable(comptime n: usize, comptime carried: u64) [n]u8 {
    var table: [n]u8 = undefined;
    for (&table, 0..) |*lane, unknown| lane.* = if (carried & (@as(u64, 1) << unknown) != 0) unknown else std.math.maxInt(u8);
    return table;
}
