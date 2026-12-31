#!/usr/bin/env python3
"""Does the speed ledger see an optimization go? Takes them out of the code one at a time, builds, and asks ledger.py.

    trial.py <worktree> <old build, or - to build alone> <folder of builds> [number]...     in a scratch worktree of its own, whose sources it changes and puts back
    trial.py <worktree> check [number]...                                   whether each still compiles without its optimization
    trial.py <worktree> take <number>                                 leaves it taken out, to see a test of its own go red; `git checkout -- <file>` puts it back

The seventeen were drawn, not chosen: the register shuffled with seed 47, per subsystem the first of each kind (held by a check, by none) that a small edit can
take out; the card's is the trap that its owner named. Passed over, as no small edit removes them: replay's estimates without branches, copies in short groups,
the DC graph from two probes, rung terms by lists, crossings on dense output, half the harmonics, sensitivity points as lanes, measuring passes for a card, one
file replacement, the fold by leaves; the step bound on each device's charges, which is a rule of accuracy; planes sized once; and the four-byte term and the narrow
rows of the pull's tables, whose own assertions refuse to compile any other size.

A removal keeps the answers right; what it costs is the ledger's to say. What it said stands in the last column of docs/OPTIMIZATIONS.md: `ledger, by trial <n>`, or `clock only, by trial <n>` where the counts stayed green.
The others it did not see: 3, 4 and 12 have tests; 15, 18, 19 and 25 bring next to nothing any more (docs/research/16-log.md).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# The register's row (its beginning), whether a check held it, the file, what stands there, what stands there without it.
OUT = [
    ("Which batches have gates, told by name", False, "src/device/model/batch.zig", "    if (models.propertiesOf(kindOf(batch)).gate) return true;\n", ""),
    ("A width for each model", True, "src/device/assembly/stage.zig", "    pub fn widthOf(layout: Layout, index: usize, call: exec.Width) exec.Width {\n", "    pub fn widthOf(layout: Layout, index: usize, call: exec.Width) exec.Width {\n        if (index < layout.offsets.len) return call;\n"),
    ("No plane for blocks nobody reads", False, "src/session/run/topology.zig", "        if (system.replayed == null and !layout.closed) layout.dropBlocks();\n", ""),
    ("Equal columns merged before cutting", False, "src/solver/linear/sparse_lu/nested_dissection/root.zig", "@as(u64, groups) * 100 < @as(u64, size) * 85", "groups > size"),
    ("Mesh factor in single precision", True, "src/session/plan/place.zig", ".{ .value = .single, .class = .tolerance, .reason = .condition_guard }", ".{ .value = .double, .reason = .condition_guard }"),
    ("Update reach read twice only", False, "src/solver/linear/held/gcr.zig", "const reach_reads = 2;", "const reach_reads = 1 << 20;"),
    ("A wave evaluates its own instances", False, "src/analysis/operating_point/waves.zig", """        const keys = scratch.keys[0..count];
""", """        count = 0;
        for (0..graph.first_instance.len) |batch| {
            const end = if (batch + 1 < graph.first_instance.len) graph.first_instance[batch + 1] else scratch.listed.len;
            for (0..end - graph.first_instance[batch]) |instance| {
                scratch.keys[count] = @as(u64, batch) << 32 | instance;
                count += 1;
            }
        }
        const keys = scratch.keys[0..count];
"""),
    ("Unknowns' rates only where watched", False, "src/analysis/tran.zig", "            if (self.watch.sides.len > 0) ", "            "),
    ("First iterate on a line", True, "src/solver/integrate/past.zig", "    const factor = G.perLane(of.factors, lane);", "    const factor = G.perLane(of.factors, lane) * F.splat(0);"),
    ("Sweep arithmetic in lanes", False, "src/analysis/window/sweep.zig", "inline else => |w| advanceAt(comptime w.lanes(),", "inline else => advanceAt(1,"),
    ("Segment heads walked in order", True, "src/analysis/dc.zig", "        if (segment.first == 0) {\n            _ = memory.reset", "        if (segment.first < std.math.maxInt(u32)) {\n            _ = memory.reset"),
    ("Huge pages under the kept memory", False, "src/session/run/memory.zig", "        if (builtin.os.tag == .linux) std.posix.madvise(block.ptr, block.len, std.os.linux.MADV.HUGEPAGE) catch {};\n", ""),
    ("Replay chosen from 500 transistors", True, "src/session/plan/registered.zig", "pub const replay_instances_min = 500;", "pub const replay_instances_min = 1 << 30;"),
    ("View never indexed by a number of the run", False, "src/analysis/window/card/kernels.zig", "if (args.index == 1) view.products[1] else view.products[0]", "view.products[args.index]"),
    ("Digits gathered in an integer", False, "src/text/reader/number.zig", "if (i - first <= 15) @floatFromInt(whole) else gathered(text[first..i])", "gathered(text[first..i])"),
    ("Equal device cards share one batch", True, "src/text/netlist/cards.zig", "        if (!entry.found_existing) {\n            entry.value_ptr", "        {\n            entry.value_ptr"),
    ("No digits for unread listings", True, "src/text/output/measure/sci.zig", "        if (w.vtable == &quiet_vtable) return;\n", ""),
    # The second draw, seed 48, among the rows that no sample shows and that were placed on a line by reading. Passed over: a build's mode, words that would have to grow,
    # parameters all worked out at once, a file rewritten a plot.
    ("Room for crossings only where one is watched", False, "src/analysis/window/root.zig", ".watches = of.watch.sides.len > 0", ".watches = true"),
    ("Sets joined by halved paths", False, "src/analysis/operating_point/supplies.zig", "            supplies.joined[at] = supplies.joined[supplies.joined[at]];\n", ""),
    ("Plain sweep as one query", False, "src/text/reader/passes.zig", "return sweep.outer == null and sweep.inner.is_source;", "return sweep.outer == null and sweep.inner.is_source and sweep.inner.spelled.len == 0;"),
    ("Krylov steps bounded by their worth", False, "src/solver/linear/torn_krylov/root.zig", "return if (bound < 1) 1 else if (bound >= depth_max) depth_max else @intFromFloat(bound);", "return if (bound < 1e300) depth_max else 1;"),
    ("A pivot order kept a decade of the plane", False, "src/solver/linear/eigen/sparse_eigen/determinant.zig", "if (determinant.orders[circle]) |*suited| pencil.symbolic = suited;", "if (determinant.orders[circle]) |*suited| _ = suited;"),
    ("Four vectors of a basis at a time, in eights", False, "src/solver/linear/eigen/sparse_eigen/window.zig", "    const whole = n - n % 8;", "    const whole = (n - n % 8) * 0;"),
    ("Fallen lane's direct factor kept", False, "src/solver/linear/torn_krylov/root.zig", "if (numeric.fallbacks[lane].epoch != numeric.epoch) pairs", "if (numeric.fallbacks[lane].epoch <= numeric.epoch) pairs"),
    ("Crossings only where sides changed", False, "src/solver/integrate/watch.zig", "            if (sideOf(new, level) == side) continue;\n            const cubic = dense_output.cubicOf(ends, node, lane, level);\n",
     "            const cubic = dense_output.cubicOf(ends, node, lane, level);\n            if (sideOf(new, level) == side) continue;\n"),
    ("Tied nodes joined before factoring", False, "src/session/run/topology.zig", "var tied = if (fixed == .taken_out and session.circuit.isLinear())", "var tied = if (fixed == .taken_out and session.circuit.isLinear() and session.circuit.batches.len > 1 << 30)"),
    # The third draw, seed 49, among all rows without a check that no draw had, the card's apart, and no line of the ledger changed after it. Passed over, as no small edit removes them:
    # the updated point, three weights a sleeper, long sums two at once, shapes by hash, the pattern dealt, the awake in packs, four closed side by side, planes from one block, narrow
    # columns, keys at compile time.
    ("Run values staged by chunks", False, "src/solver/linear/sparse_lu/", ("front.zig|pub const wide_supernode: u32 = chunk_steps;", "front.zig|const chunk_steps = 16;", "tile.zig|const staged_steps = 32;"),
     ("pub const wide_supernode: u32 = 16;", "const chunk_steps = 1;", "const staged_steps = 1;")),
    ("One element alone at width 1", False, "", "the model compiler's own since DECISIONS ML19: nothing here to take out; the row keeps its number", ""),
    ("Thin factor shared by four workers", False, "src/session/run/admission.zig", "const crew_max = 4;", "const crew_max = 1;"),
    ("When tiles are worth planning", False, "src/solver/linear/sparse_lu/tile.zig", ("pub const lane_use_min = 0.5;", "const pairs_per_step_min = 16;"), ("pub const lane_use_min = 0.0;", "const pairs_per_step_min = 0;")),
    ("16,384 unknowns before a second worker", False, "src/solver/nonlinear/newton.zig", "const alone_chunk = 4 * exec.chunk_len;", "const alone_chunk = exec.chunk_len;"),
    ("Coupling capacitors lumped in the preconditioner", False, "src/session/run/topology.zig", "        defer gpa.free(lumped);\n", "        defer gpa.free(lumped);\n        @memset(lumped, false);\n"),
    ("Tables only listed for short sessions", False, "src/session/run/admission.zig", "return if (expectedRefactors(queries) >= grouped_iterations_min) .grouped else .listed;", "return if (expectedRefactors(queries) >= 0) .grouped else .listed;"),
    ("Dense rows kept out of the graph", False, "src/solver/linear/sparse_lu/minimum_degree.zig", "const dense_degree: u32 = @max(16, 10 * root);", "const dense_degree: u32 = @max(16, 10 * root) + 2 * n;"),
    ("Rails' lists amended, not rewritten", False, "src/solver/linear/sparse_lu/independent_sets.zig", ("rail.* = if (degree >= least) count", "count += @intFromBool(degree >= least);"), ("rail.* = if (degree >= least and least > 1 << 31) count", "count += @intFromBool(degree >= least and least > 1 << 31);")),
    ("Text on a cache line", False, "src/text/reader/files.zig", '.@"64", ', '.@"1", '),
    # Of what came in with the lines `T`, `O` and `Y` (9100cc19), each held by a test already. The deck `lines`: +4.69% without 37, no end without 38; 39 it does not see, for it has no held factor.
    ("A line's past forgotten by halves", True, "src/device/assembly/lines.zig", "if (half < 32 or times.items[half + 2] >= time - lines.longest) continue;", "if (times.items.len > 0) continue;"),
    ("A step as far as the wave that arrives is straight", True, "src/device/assembly/lines.zig", "            if (step == horizon) break;", "            if (step > 0) return step;"),
    ("A line's currents out of the held solve", True, "src/session/run/admission.zig", "    assembly.setMoving(circuit, layout, &stage);\n", ""),
    ("A search for one byte, not for two", False, "src/text/reader/files.zig", "std.mem.findScalarPos(u8, text, from, '\\\\')", 'std.mem.findPos(u8, text, from, "\\\\\\\\")'),
    ("A plain column is read in the pass's own loop", False, "src/text/output/measure/column.zig", "    pub inline fn get(", "    pub fn get("),
    ("A pack of neighbours that are all awake carried whole", True, "src/device/assembly/replayed.zig", "const all = std.math.maxInt(u64);", "const all = 0x9E37_79B9_7F4A_7C15;"),
    ("A block that is all awake not carried along its old lines", False, "src/device/assembly/replay.zig", "        if (std.mem.allEqual(u64, awake, std.math.maxInt(u64))) return;\n", ""),
    ("Terminals gathered by fours", False, "src/device/assembly/replay.zig", "const fours = if (lanes == 1) std.mem.alignBackward(usize, column.len, 4) else 0;", "const fours = 0;"),
    ("The larger of two in one instruction", False, "src/solver/nonlinear/budget.zig", "return F.select(F.cmp(.gt, a, b), a, b);", "return @max(a, b);"),
    # By name, with the branch that brought them (UC1, KR13).
    ("A stretch of charges reads its own columns", False, "src/device/assembly/step_charges.zig", "        return listed[std.sort.partitionPoint(T, listed, first, struct {", "        if (listed.len > 0) return listed;\n        return listed[std.sort.partitionPoint(T, listed, first, struct {"),
    ("Whose cell it is, by halving", False, "src/device/assembly/stage.zig", "        while (high - low > 1) {\n            const middle = (low + high) / 2;\n            if (layout.offsets[middle].first_cell <= cell_) low = middle else high = middle;\n        }", "        while (low + 1 < high and layout.offsets[low + 1].first_cell <= cell_) low += 1;\n        high = low;"),
    ("The circuit of the question runs", False, "tools/spice.zig", "        defer if (deck.searches()) {", "        defer if (passes.len > 0) {"),
    ("Transforms of a period by packed tables, in lanes", True, "src/solver/steady/spectral.zig", "const width = 16;", "const width = 2;"),
    ("A layout's start without its wires", False, "src/analysis/operating_point/late.zig", "if (!rests and !raised and afloat.always and", "if (false and !rests and !raised and afloat.always and"),
    ("Shooting by products with the period's map", True, "src/analysis/pss.zig", "        update.start(mismatch, context.pool, context.width);\n", "        for (0..n) |_| _ = flow.carry(context, periods, mismatch, last_stretch, false);\n        update.start(mismatch, context.pool, context.width);\n"),
    ("One space of answers for a sweep about a period", True, "src/analysis/periodic/sweep.zig", "const first_round = 8;", "const first_round = 1 << 20;"),
    # What a card a transistor costs beside alike ones (UC2).
    ("Small cards of one kernel in one batch", True, "src/text/netlist/joining.zig", "const whole = 8;", "const whole = 0;"),
    ("Unlike cards in one vector", True, "src/", ("device/assembly/run.zig|    const is_shared = mixture.has_held or width.lanes() >= kernel.mixture.width and lanes % kernel.mixture.width != 0;", "text/netlist/cards.zig|const whole_max = 1000;"),
     ("    const is_shared = width.lanes() > 64 and lanes > 64;", "const whole_max = 1 << 30;")),
    ("Tables of a small batch kept", True, "src/device/kernel/mixture.zig", "const ready_max = 64 * 1024;", "const ready_max = 0;"),
    ("A card held as another's words", True, "src/text/netlist/cards.zig", "const whole_max = 1000;", "const whole_max = 1 << 30;"),
    ("One piece without the pool", False, "src/device/kernel/library.zig", "    if (pieces == 1) return Cut.piece(&.{ .batches = batches, .total = total, .pieces = 1 }, 0, 0);\n", ""),
    ("A card's names by a table and its set-up once", True, "src/", ("vera/card.zig|            var slot = hashOf(name);\n            while (names.slots[slot] != none) : (slot = (slot + 1) & (size - 1)) {\n                if (std.ascii.eqlIgnoreCase(spelled[names.slots[slot]], name)) return names.slots[slot];\n            }\n",
     "vera/card.zig|!derivesRetained(V)"), ("            _ = names;\n            for (spelled, 0..) |own, at| if (std.ascii.eqlIgnoreCase(own, name)) return @intCast(at);\n", "(!derivesRetained(V) or true)")),
    ("Devices' own nodes in one walk a worker", True, "src/solver/linear/matrix/reduction.zig", "std.math.clamp(giving.elements / Giving.piece_least, 1, pool.workerCount())", "@max(giving.elements, 1)"),
    ("Equal parts of a circuit run once", False, "src/session/run/folded.zig", "    if (!session.folds) return null;", "    if (true or !session.folds) return null;"),
    # What a step pays over a small circuit (SC25).
    ("Pool of one runs in place", False, "src/base/exec/pool.zig", "        if (chunk_count <= 1) return for (0..chunk_count) |_| function(context, @as(u32, 0), @as(u32, 0));\n", "        if (chunk_count == 0) return;\n"),
    ("A pass reads a copy of its context", False, "src/solver/integrate/elements.zig", "                const own = of.context.*;\n                pass(Group(W, .entries), &own, 0, first, wide_end);\n                pass(Group(1, .entries), &own, 0, wide_end, end);\n", "                pass(Group(W, .entries), of.context, 0, first, wide_end);\n                pass(Group(1, .entries), of.context, 0, wide_end, end);\n"),
    ("A lane settled where its state stands", False, "src/solver/integrate/clock.zig", "            result.* = decide(lane, clock.breakpoints[clock.starts[index]..clock.starts[index + 1]], &state, outcome);\n", "            state, result.* = verdict(lane.*, clock.breakpoints[clock.starts[index]..clock.starts[index + 1]], state, outcome);\n"),
]


def taken(tree, at):
    """Takes number `at` out of `tree`; says what the files were."""
    _, _, path, before, after = OUT[at]
    whole = {}
    for a, b in zip((before,) if isinstance(before, str) else before, (after,) if isinstance(after, str) else after):
        name, _, a = a.rpartition("|") if path.endswith("/") else ("", "", a)
        full = os.path.join(tree, path + name)
        text = open(full).read()
        whole.setdefault(full, text)
        if a not in text:
            sys.exit(f"{path}{name}: {a[:60]!r} is not there")
        open(full, "w").write(text.replace(a, b))
    return whole


def put_back(whole):
    for full, text in whole.items():
        open(full, "w").write(text)


def zig(tree, *words):
    return subprocess.run([sys.executable, "-m", "ziglang", "build", *words], cwd=tree, capture_output=True, text=True, stdin=subprocess.DEVNULL)


def main():
    if sys.argv[2:3] == ["take"]:
        print(*taken(sys.argv[1], int(sys.argv[3]) - 1), "without:", OUT[int(sys.argv[3]) - 1][0])
        return
    if sys.argv[2:3] == ["check"]:
        for at in [int(word) - 1 for word in sys.argv[3:]] or [at for at, row in enumerate(OUT) if row[2]]:
            whole = taken(sys.argv[1], at)
            built = zig(sys.argv[1], "check")
            put_back(whole)
            print(at + 1, OUT[at][0], "compiles" if built.returncode == 0 else built.stderr[-1200:], flush=True)
        return
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    tree, old, builds = map(os.path.abspath, sys.argv[1:4])  # <old build> may be what `ledger.py record` wrote of it
    for at in [int(word) - 1 for word in sys.argv[4:]] or [at for at, row in enumerate(OUT) if row[2]]:
        name, held, *_ = OUT[at]
        new = os.path.join(builds, f"trial-{at + 1}")
        print(f"\n== {at + 1} {name} ({'a check holds it' if held else 'no check'})", flush=True)
        whole, reader = taken(tree, at), OUT[at][2].startswith("src/text/")  # the driver has neither
        try:
            for step in (["programs"],) if reader else (["vs-driver", "-Doptimize=ReleaseFast"], ["programs"]):
                if os.path.exists(os.path.join(new, "bin", "circuit-spice" if step == ["programs"] else "vs-driver")):
                    continue  # of an earlier turn
                built = zig(tree, *step, *os.environ.get("LEDGER_BUILD", "").split(), "--prefix", new)
                if built.returncode:
                    print(f"does not build: {built.stderr[-1500:]}", flush=True)
                    break
            else:
                if old == os.path.abspath("-"):  # to build them ahead
                    continue
                subprocess.run([sys.executable, os.path.join(HERE, "ledger.py"), "counts", old, new])
        finally:
            put_back(whole)


if __name__ == "__main__":
    main()
