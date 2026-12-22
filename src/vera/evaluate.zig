//! The chunk entries of a generated device: one chunk of a batch's columns
//! in (`abi.Chunk`); per element, one instance at one lane, VerA's own
//! entry point at that point out, written to the chunk's output columns.
//! `linearize` and `residual` run `evalQ` (or `eval`) in VerA's reference
//! family with the card's collapse applied, and write the layout's outputs
//! in staging order times `$mfactor`; their wide forms run the same in
//! VerA's batch family, 4 or 8 points per call, grouped by the region
//! signature each point left at its last evaluation, and write each point's
//! new one; `seed` gives VerA's cold-start point; `limit` runs VerA's
//! `limit`; `accept` runs `updateState` then `stateCtl(.commit)`; `noise`
//! gives the white generators' densities. Every element is computed as if
//! alone (the batch family is exact per point), so a chunk's bytes depend
//! neither on where the core cut the batch nor on the width.
//! Cites: VerA 0.23.0 `lib/contract.zig`, `docs/host/device.md` and
//! `state.md` (the call order); LRM 6.3.6 (`$mfactor`, which VerA leaves
//! to its host); docs/DECISIONS.md M5 to M10 and ML2.
//!
//! Contents:
//! - `pub fn Evaluation(comptime V: type) type`: the chunk entries of device `V`.
//!     - `pub fn linearize(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn linearizeW4(chunk: *const abi.Chunk) callconv(.c) void`, `linearizeW8`
//!     - `pub fn residual(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn residualW4(chunk: *const abi.Chunk) callconv(.c) void`, `residualW8`
//!     - `pub fn seed(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn limit(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn accept(chunk: *const abi.Chunk) callconv(.c) void`
//!     - `pub fn noise(chunk: *const abi.Chunk) callconv(.c) void`
//! - `pub fn instanceOf(comptime V: type, values: *const [Tables(V).value_count]f64) V.Instance`: VerA's instance at the core's values.
//! - `pub fn multiplier(comptime V: type, instance: V.Instance) f64`: the instance's `$mfactor`.

const std = @import("std");
const assert = std.debug.assert;
const vera = @import("contract");
const abi = @import("vera_abi");
const tables = @import("tables.zig");
const Tables = tables.Tables;
const bits = tables.bits;

/// VerA's DC operating point: every evaluation's `SimState` (docs/DECISIONS.md M6).
const sim: vera.SimState = .{};

/// Elements an evaluation holds before it writes them: sixteen `f64` fill
/// two cache lines of each output column (eight measured 4% slower on
/// BSIM4, thirty-two 3 to 16%: research/bottlenecks/logs/eval_*).
const block = 16;

/// Elements a wide entry orders by region at once: a chunk of the core's
/// (57 BSIM4 elements) fits one, and one window's outputs stay in the
/// cache while its scattered points are written.
const window = 256;

/// The chunk entries of device `V`.
pub fn Evaluation(comptime V: type) type {
    const T = Tables(V);
    const n = T.unknown_count;
    const deriv_reads: u64 = if (@hasDecl(V, "deriv_reads")) V.deriv_reads else T.all;
    const ddx_reads: u64 = if (@hasDecl(V, "ddx_reads")) V.ddx_reads else T.all;
    const batched = @hasDecl(V, "batch_ok") and V.batch_ok;
    return struct {
        /// The family options of a basis: the card's collapse applied by
        /// the circuit, and in the reduced basis each merged unknown on its
        /// root's lane (VerA's `collapse_full`).
        fn options(comptime basis: tables.Basis) vera.RefOptions {
            return .{ .collapse_applied = true, .merged = if (basis == .reduced) T.merged else &.{} };
        }
        /// VerA's reference family with a lane per unknown the body
        /// differentiates by (in `basis`), or with only the lanes `ddx`
        /// reads, whose values are bit-equal to the full one's.
        fn Family(comptime basis: tables.Basis, comptime full: bool) type {
            return vera.RefFamily(f64, &laneTable(n, if (full) deriv_reads else ddx_reads), options(basis));
        }
        const Full = Family(.full, true);
        const Plain = Family(.full, false);
        /// No lane: the hooks that read values only.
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

        /// `linearize` at 4 points per call: the same bits per element.
        pub fn linearizeW4(chunk: *const abi.Chunk) callconv(.c) void {
            wide(4, true, chunk);
        }

        /// `linearize` at 8 points per call: the same bits per element.
        pub fn linearizeW8(chunk: *const abi.Chunk) callconv(.c) void {
            wide(8, true, chunk);
        }

        /// `residual` at 4 points per call: the same bits per element.
        pub fn residualW4(chunk: *const abi.Chunk) callconv(.c) void {
            wide(4, false, chunk);
        }

        /// `residual` at 8 points per call: the same bits per element.
        pub fn residualW8(chunk: *const abi.Chunk) callconv(.c) void {
            wide(8, false, chunk);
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
            if (comptime !@hasDecl(V, "updateState")) return;
            @setEvalBranchQuota(100_000);
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                const values = valuesAt(chunk.inputs + n, element);
                var instance = instanceOf(V, &values);
                var staged: V.State = .{};
                inline for (@typeInfo(V.State).@"struct".field_names) |field| {
                    @field(staged, field) = tables.fromWord(@FieldType(V.State, field), values[stateIndex("staged__" ++ field)]);
                }
                const moved = V.updateState(Bare, model, &instance, pointAt(chunk.inputs, element), &staged, sim);
                _ = V.stateCtl(model, &instance, &staged, .commit);
                inline for (T.state_fields, 0..) |field, k| {
                    const value = if (comptime std.mem.startsWith(u8, field, "staged__")) @field(staged, field["staged__".len..]) else @field(instance, field);
                    chunk.outputs[k][element] = if (moved == .ok) tables.toWord(value) else std.math.nan(f64);
                }
            }
        }

        /// Inputs: unknowns, instance fields, state. Outputs: per mapped
        /// generator `coeff^2 * white * $mfactor`; NaN for a generator whose
        /// term is correlated or has a flicker part (docs/DECISIONS.md M10).
        pub fn noise(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.generator_list.len == 0) return;
            const model = modelOf(chunk.card);
            assert(chunk.first <= chunk.end);
            for (chunk.first..chunk.end) |element| {
                const values = valuesAt(chunk.inputs + n, element);
                const instance = instanceOf(V, &values);
                const terms = V.noisePsd(Bare, pointAt(chunk.inputs, element), model, &instance, sim);
                inline for (T.generator_list, 0..) |index, k| {
                    const term = terms[index];
                    const white = term.corr_with == null and term.flicker == 0;
                    chunk.outputs[k][element] = if (white) multiplier(V, instance) * term.coeff * term.coeff * term.white else std.math.nan(f64);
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

        /// VerA's batch family of `W` points in the basis the wide entries
        /// batch: `Family(T.wide_basis, full)` at every point.
        fn Batch(comptime W: usize, comptime full: bool) type {
            return vera.RefBatch(W, f64, &laneTable(n, if (full) deriv_reads else ddx_reads), options(T.wide_basis));
        }

        /// Evaluates the chunk `W` points per call in `Batch(W, full)`,
        /// `window` elements at a time, each window's points ordered by the
        /// region they left last (stable, so a chunk with no signatures runs
        /// in element order), and writes each point's outputs to its own
        /// element and its new region beside it. A model that is not exact
        /// per point in a batch runs `evaluate`.
        fn wide(comptime W: usize, comptime full: bool, chunk: *const abi.Chunk) void {
            if (comptime !batched) return evaluate(full, chunk);
            if (tables.basisOf(V, chunk.card) != T.wide_basis) return evaluate(full, chunk);
            @setEvalBranchQuota(1_000_000);
            assert(chunk.first <= chunk.end);
            const model = modelOf(chunk.card);
            var first = chunk.first;
            while (first < chunk.end) : (first += window) {
                const end = @min(chunk.end, first + window);
                var keys: [window]u32 = undefined;
                const order = keys[0 .. end - first];
                for (order, 0..) |*key, offset| {
                    const region: u32 = if (chunk.regions) |regions| regions[first + offset] else 0;
                    key.* = region << 16 | @as(u32, @intCast(offset));
                }
                if (chunk.regions != null) std.sort.pdq(u32, order, {}, std.sort.asc(u32));
                var class_first: usize = 0;
                while (class_first < order.len) {
                    const region = order[class_first] >> 16;
                    var class_end = class_first + 1;
                    while (class_end < order.len and order[class_end] >> 16 == region) class_end += 1;
                    // A known region's points that fill no group run one at a
                    // time: a group of differing points costs a run per path,
                    // a whole group's work each. Points with no region yet
                    // (zero) run in groups, which give them theirs.
                    const grouped = if (region == 0) class_end else class_first + (class_end - class_first) / W * W;
                    var at = class_first;
                    while (at < grouped) : (at += W) {
                        var elements: [W]usize = undefined;
                        const count = @min(W, grouped - at);
                        for (&elements, 0..) |*element, w| element.* = first + (order[at + @min(w, count - 1)] & 0xffff);
                        group(W, full, chunk, model, elements, count);
                    }
                    for (order[grouped..class_end]) |key| one(full, chunk, model, first + (key & 0xffff));
                    class_first = class_end;
                }
            }
        }

        /// Element `element` alone in the wide basis's one-point family: the
        /// bits its group would give it, and its region left as it was.
        fn one(comptime full: bool, chunk: *const abi.Chunk, model: *const V.Model, element: usize) void {
            const S = Family(T.wide_basis, full);
            const outputs = comptime outputsOf(full);
            const x = pointAt(chunk.inputs, element);
            const values = valuesAt(chunk.inputs + n, element);
            var instance = instanceOf(V, &values);
            const both = if (@hasDecl(V, "evalQ")) V.evalQ(S, &x, model, &instance, sim) else .{ .res = V.eval(S, &x, model, &instance, sim), .q = .{} };
            const m = multiplier(V, instance);
            inline for (outputs, 0..) |output, index| {
                chunk.outputs[index][element] = m * switch (output.plane) {
                    .f => both.res[output.row].val(),
                    .g => if (comptime laneOf(T.wide_basis, T.pattern[output.row], output.column)) both.res[output.row].ddxAt(output.column) else constantPartial(model, output.row, output.column),
                    .q => both.q[output.row].val(),
                    .c => if (comptime laneOf(T.wide_basis, T.site_pattern[output.row], output.column)) both.q[output.row].ddxAt(output.column) else 0,
                };
            }
        }

        /// One call of the batch family at `elements`, of which the first
        /// `count` are written (a short group repeats its last point, whose
        /// path it shares, so it costs no run of its own).
        fn group(comptime W: usize, comptime full: bool, chunk: *const abi.Chunk, model: *const V.Model, elements: [W]usize, count: usize) void {
            const S = Batch(W, full);
            const outputs = comptime outputsOf(full);
            assert(count >= 1);
            assert(count <= W);
            // A run of consecutive elements (a stable sort keeps a region's
            // elements in order) loads and stores whole vectors.
            var run = count == W;
            inline for (1..W) |w| run = run and elements[w] == elements[0] + w;
            var x: [n]S.V = undefined;
            for (&x, chunk.inputs[0..n]) |*value, column| {
                if (run) {
                    value.* = column[elements[0]..][0..W].*;
                    continue;
                }
                var points: [W]f64 = undefined;
                inline for (&points, elements) |*point, element| point.* = column[element];
                value.* = points;
            }
            var instances: [W]V.Instance = undefined;
            var pointers: [W]*const anyopaque = undefined;
            var multipliers: [W]f64 = undefined;
            for (&instances, &pointers, &multipliers, elements) |*instance, *pointer, *factor, element| {
                const values = valuesAt(chunk.inputs + n, element);
                instance.* = instanceOf(V, &values);
                pointer.* = instance;
                factor.* = multiplier(V, instance.*);
            }
            S.setInstances(pointers);
            const both = if (@hasDecl(V, "evalQ")) V.evalQ(S, &x, model, &instances[0], sim) else .{ .res = V.eval(S, &x, model, &instances[0], sim), .q = .{} };
            const m: S.V = multipliers;
            inline for (outputs, 0..) |output, index| {
                const value: [W]f64 = m * switch (output.plane) {
                    .f => both.res[output.row].v,
                    .g => partialWide(S, model, both.res[output.row], output.row, output.column),
                    .q => both.q[output.row].v,
                    .c => if (comptime laneOf(T.wide_basis, T.site_pattern[output.row], output.column)) S.partialOf(both.q[output.row], output.column) else @as(S.V, @splat(0)),
                };
                const column = chunk.outputs[index];
                if (run) {
                    column[elements[0]..][0..W].* = value;
                } else inline for (elements, value, 0..) |element, point, w| {
                    if (w < count) column[element] = point;
                }
            }
            if (chunk.regions) |regions| {
                const signatures: [W]u16 = if (@hasDecl(V, "batch_lead")) S.regions() else @splat(0);
                for (elements[0..count], signatures[0..count]) |element, signature| regions[element] = signature;
            }
        }

        /// `partial` at every point of a batch value, in the wide basis.
        fn partialWide(comptime S: type, model: *const V.Model, value: anytype, comptime row: usize, comptime column: usize) S.V {
            if (comptime laneOf(T.wide_basis, T.pattern[row], column)) return S.partialOf(value, column);
            return @splat(constantPartial(model, row, column));
        }

        /// Whether output column `column` of a row or site staging the
        /// columns `columns` reads a lane of `basis`: the body differentiates
        /// by it and, in the reduced basis, it is the first of the staged
        /// columns that share its root. The root's lane holds the partial by
        /// every unknown merged into it, so it is staged once per row, and
        /// the core's pull adds the others' zeros into the same column of
        /// the matrix.
        fn laneOf(comptime basis: tables.Basis, comptime columns: u64, comptime column: usize) bool {
            if (deriv_reads & (@as(u64, 1) << column) == 0) return false;
            if (basis == .full or T.merged.len == 0) return true;
            const root = T.merged[column] orelse column;
            for (bits(columns & deriv_reads)) |other| {
                if ((T.merged[other] orelse other) == root) return other == column;
            }
            unreachable;
        }

        /// Evaluates `block` elements at a time into one row each, then
        /// writes each output's `block` values side by side: one store
        /// stream per output and block rather than per element. On BSIM4's
        /// 142 outputs the per-element streams were about a third of the
        /// entry's time.
        fn evaluate(comptime full: bool, chunk: *const abi.Chunk) void {
            switch (tables.basisOf(V, chunk.card)) {
                inline else => |basis| evaluateIn(basis, full, chunk),
            }
        }

        /// `evaluate` in `basis`.
        fn evaluateIn(comptime basis: tables.Basis, comptime full: bool, chunk: *const abi.Chunk) void {
            @setEvalBranchQuota(1_000_000);
            const S = Family(basis, full);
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
                    const m = multiplier(V, instance);
                    inline for (outputs, 0..) |output, index| {
                        row[index] = m * switch (output.plane) {
                            .f => both.res[output.row].val(),
                            .g => if (comptime laneOf(basis, T.pattern[output.row], output.column)) both.res[output.row].ddxAt(output.column) else constantPartial(model, output.row, output.column),
                            .q => both.q[output.row].val(),
                            .c => if (comptime laneOf(basis, T.site_pattern[output.row], output.column)) both.q[output.row].ddxAt(output.column) else 0,
                        };
                    }
                }
                for (chunk.outputs[0..outputs.len], 0..) |column, index| {
                    for (column[first..][0..count], rows[0..count]) |*value, *row| value.* = row[index];
                }
            }
        }

        /// `d row / d column` where no lane carries it: the constant partial
        /// VerA's `jac_const` gives where the card applies it, else 0 (a
        /// merged unknown, whose share its root's lane holds).
        fn constantPartial(model: *const V.Model, comptime row: usize, comptime column: usize) f64 {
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

        fn stateIndex(comptime field: []const u8) usize {
            @setEvalBranchQuota(100_000);
            inline for (T.state_fields, T.instance_fields.len..) |candidate, k| if (comptime std.mem.eql(u8, candidate, field)) return k;
            comptime unreachable;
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

// ---- private ----

/// A `RefFamily` lane table over `n` unknowns: unknown `u` carried as lane
/// `u` when `carried` holds it.
fn laneTable(comptime n: usize, comptime carried: u64) [n]u8 {
    var table: [n]u8 = undefined;
    for (&table, 0..) |*lane, unknown| lane.* = if (carried & (@as(u64, 1) << unknown) != 0) unknown else std.math.maxInt(u8);
    return table;
}
