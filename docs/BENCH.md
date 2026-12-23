# The bottleneck bench

The owner's sixth property: for each known kind of problem, one command
says where this simulator is weakest. The bench is a set of known cases in
`bench/`, a runner that drives each case through the session spine with
the probe compiled in, and a report that sets every region of the spine
beside its ceilings and names the weakest one. It adds no stage of its own:
the regions are `probe.Region`, the spine's stages, and nothing finer
(build brief 4.11).

```
zig build bench                                   # every case
zig build bench -- postlayout_thick_dc
zig build bench > bench.tsv                       # the TSV alone; the table stays on the terminal
```

The TSV goes to standard output and the table to standard error. The bench
is built from its own instance of the module graph, ReleaseFast with the
probe in, whatever `-Doptimize` and `-Dprobe` say (DECISIONS V2): a build
without the probe records nothing, and a Debug build times its safety
checks. `tools/bench.zig` asserts both at compile time.

## 1. The regions and their items

Each region is one stage of the spine, opened and closed once per batch by
the spine itself (docs/ARCHITECTURE.md sections 3 and 15). Its `items` are
the stage's own unit, so `ns/item` is the stage's cost per unit of work.

| Region | Stage, as built | Item |
|---|---|---|
| `plan` | `run`: the batch's features and `plan.place` | queries placed (the lanes of the batch) |
| `schedule` | `run`: the request table, the dependency DAG, lane gathering, the session's per-row tables and pools; `op.run`: a batch's lanes gathered and its planes made | rows gathered; lanes, per batch |
| `symbolic` | `run`: the device layout, the technique's system (patterns, pull maps), the sparse LU's symbolic step (and the dense factor's shape when pinned); once per pattern | slots of the Jacobian |
| `stamp_linear` | `op.Batch.start`: the step-size planes (constant batches pulled, linear elements stamped by slot, source values); once per lane batch | slots and rows written, times lanes |
| `transfer` | host to device and back | bytes (no case runs on a card: never opened) |
| `launch_sync` | kernel launches and their syncs | launches (never opened) |
| `evaluate` | `assembly.linearize`: one region per device batch, the device limiting (`Limit`, `Shift`: EM1's junctions, SQL's gate and drain) inside it (request 14, DECISIONS L3, C6) | instances times lanes |
| `assemble` | the technique's `assemble`: the iteration plane pulled, `J = G_step + G`, the residual `G_step x + offset + f` (one matrix-vector product); then, while some lane is on a rung of the ladder or holds nodesets, `homotopy.load` (a second call) | slots and rows, times lanes; for the load, the entries it wrote |
| `factor` | `direct.factor` (each lane's first, pivoted factor, then replays; or dense LU, pinned) and the singular flags | multiply-add pairs done, every lane's |
| `solve` | the right-hand side `-r` and `direct.solve` | right-hand sides |
| `converge` | `assembly.limitedLanes` (the lanes a limit hook moved), `newton.accept` (the acceptance test and the update) and the continuation ladder's step (each lane whose solve ended takes its next rung) | lanes still iterating, per iteration: over a run, the ladder records' iterations |
| `step_control` | truncation error and step choice | steps (no transient: never opened) |
| `events` | event location, restarts, digital engines | events (never opened) |
| `commit_snapshot` | device state commit and restore | bytes (never opened) |
| `output` | `op.run`: a batch's results into the session's rows, its planes freed; `run`: the names, the report, `run.publish` through `src/output/` (no file in the bench), the session's teardown | bytes |

The spine charges a lane batch's regions to its first query and the
`schedule` and `output` regions to worker 0 and query 0 (request 14); the
bench sums every region over every query and worker, so a case's numbers do
not depend on where a charge lands.

## 2. The cases

Each case is one file in `bench/` (section 5). No case pins a linear
solver: the planner's default, sparse LU with frozen-pattern replay, runs
every case (DECISIONS K7). The bench builder held the large cases at what
dense LU factored in a few seconds; under sparse LU the large ring is at the
research's 10k transistors and both post-layout cases at about 73k
unknowns, the smallest real design of brief 2.5, each a few seconds a run.

| Case | Win-table row | Circuit (generator) | Unknowns | Expected (research) | Status |
|---|---|---|---|---|---|
| `prelayout_single_small` | Pre-layout, single circuit | ring of 25 inverters (`ring`) | 27 | evaluate | runnable |
| `prelayout_single_large` | Pre-layout, single circuit | ring of 10,001 inverters (`ring`), the research's 10k transistors | 10,003 | evaluate | runnable |
| `prelayout_sweep` | Pre-layout sweeps | the small ring at 64 supply values, one lane batch | 27 x 64 lanes | evaluate (argued) | runnable |
| `tran_prelayout_single` | Pre-layout, single circuit | ring of 333 inverters in transient from the kicked state (`ring`, `kicked`), 20 ns | 335 | evaluate | runnable (section 12) |
| `tran_prelayout_sweep` | Pre-layout sweeps | the small ring in transient at 64 supply values, one lane batch, each lane on its own grid | 27 x 64 lanes | evaluate (argued) | runnable (section 12) |
| `cold_op_deep_chain` | Cold operating point | chain of 200 inverters, input at mid-rail (`chain`) | 204 | converge | runnable; converges on gmin stepping (section 4.4) |
| `postlayout_thin_dc` | Post-layout, single run | ring of 6,667 inverters, every wire an RC ladder of 10 segments (`ring`, `ladder`) | 73,339 | stamp_linear | runnable |
| `tran_postlayout_thin` | Post-layout, single run | the thin ring in transient from the kicked state, 1 ns | 73,339 | stamp_linear | runnable (section 12) |
| `postlayout_thick_dc` | Post-layout, single run | 64 x 192 SRAM-like array on an RC supply mesh, RC bit and word lines, coupled bit-line pairs (`sram`, `mesh`) | 73,731 | factor | runnable |
| `ensemble_op` | Ensemble moments | the small ring at 1,024 supply draws (golden-ratio sequence, 5% either side) | 27 x 1,024 lanes | solve | runnable |
| `mixed_signal_counter` | Mixed-signal | a ripple counter of eight toggle flip-flops (the digital primitive), each output into an RC that clocks the next, a 50 MHz clock over 32 periods in transient (`digital.ripple`) | 18 | events | runnable (section 17) |
| `two_time_scales` | Widely separated time scales | 101-stage ring fed through a 1 ms RC (`ring`, slow supply) in transient from the kicked state, 20 ns | 104 | step_control | runnable (section 12) |
| `periodic_steady_state` | Periodic and RF | 11-stage ring (`ring`), its period found by shooting from the kicked state after 10 settling periods, 200 steps a period | 13 | solve (argued from counts) | runnable (section 17) |
| `harmonic_balance` | Periodic and RF | a 10 kHz sine into an RC ladder of 24 sections with a junction at every node (`drivenLadder`), 16 harmonics, harmonic balance pinned | 26 | solve | runnable (section 17) |
| `noise_one_instant` | Noise at one instant | 11-stage ring, whose crossing jitter is noise sampled at an instant | 13 | solve | known gap: the transient's trajectory for A6 (request 32); plain noise at the operating point runs, 1 MHz to 100 GHz (section 13) |
| `dc_sweep` | Pre-layout sweeps | the small ring's supply swept 1.2 to 2.0 V in 64 points, a `dc` analysis, every point a lane | 27 x 64 lanes | evaluate (argued) | runnable (section 13) |
| `ac_sweep` | Pre-layout sweeps | ring of 101 inverters, every wire an RC ladder of 10 segments, AC from the supply at 20 points a decade, 1 MHz to 100 GHz (101 frequency lanes) | 1,113 x 101 lanes | factor | runnable (section 13) |
| `prelayout_bsim4_small` | Pre-layout, single circuit | chain of 50 CMOS inverters of BSIM4 (`cmosChain`), input low | 54 | evaluate | runnable (section 11) |
| `prelayout_bsim4_large` | Pre-layout, single circuit | chain of 5,000 BSIM4 inverters, the research deck's 10k transistors | 5,004 | evaluate | runnable (section 11) |
| `prelayout_bsim4_sweep` | Pre-layout sweeps | the 50-stage BSIM4 chain at 64 supply values, 1.0 to 1.2 V | 54 x 64 lanes | evaluate | runnable (section 11) |
| `postlayout_bsim4_dc` | Post-layout, single run | chain of 500 BSIM4 inverters, every wire after the first an RC ladder of 10 segments | 5,494 | evaluate | runnable (section 11) |
| `tran_prelayout_bsim4_single` | Pre-layout, single circuit | chain of 500 BSIM4 inverters under the transient fixture's pulse train, 2 ns, from the input-low state (`cmosLow`) | 504 | evaluate | runnable (section 14) |
| `tran_prelayout_bsim4_sweep` | Pre-layout sweeps | the 25-stage BSIM4 chain in transient at 16 supply values, 1.0 to 1.2 V, one lane batch | 29 x 16 lanes | evaluate | runnable (section 14) |
| `tran_postlayout_bsim4` | Post-layout, single run | chain of 100 BSIM4 inverters, every wire after the first an RC ladder of 10 segments, in transient, 2 ns | 1,094 | stamp_linear | runnable (section 14) |
| `postlayout_bsim4_mesh_dc` | Post-layout, single run | 24 rows of 24 BSIM4 inverters on two RC supply meshes, RC wires coupled row to row (`cmosGrid`) | 3,940 | evaluate (the factor binds here) | runnable; N2's kill test (section 16) |

Every circuit but the seven `bsim4` cases uses the five hand-written models
and the builder's linear elements only: RT is a gate's load (20 kOhm), SQL
its transistor (k = 1 mA/V^2, vth 0.5 V), CNL its output load (10 fF), on a
1.8 V supply. The `bsim4` cases use the production model `bsim4va`
(DECISIONS M1 to M12) with the round-4 deck's two cards
(`bench/cards/*.zon`, written by `tools/cards.py` from
`pre_chain_bsim4_10k.sp`): n 0.4/0.1 um, p 0.8/0.1 um, 1.2 V supply.
Every case's evidence string cites the brief or a report; the report prints
it under the verdict.

A known-gap case builds its circuit and runs the part of its dependency
graph that exists: the operating point its transient or steady state would
start from, or for `noise_one_instant` plain noise at that operating point.
Its regions are printed, labelled as what runs in the gap's place, and no
weakest region is named for it.

The deep chain is the only case that uses `chain`. The pre-layout and thin
post-layout cases use rings, whose closed loop keeps the iterate's Jacobian
well conditioned; when they were chosen a chain of more than eleven stages
did not survive Newton's second iterate (section 4.4). Both kinds were in
the research's thin decks ("chain, ring").

## 3. Reading the report

Per case: a heading (row, size), a line with the outcome and the plan
(queries, failed lanes, Newton iterations, unknowns, linear solver, lane
width, workers), the wall time (the median of five repeats after one
warm-up, and its spread), then one line per region, largest first:

| Column | Meaning |
|---|---|
| share | the region's median over the wall median |
| calls, items | exact; identical in every run and for every worker count, or the bench stops |
| ns/item | median nanoseconds per item |
| median ms, spread | the median of the five repeats, and (slowest - fastest) / median |
| rate ns/item | the machine file's time for one item, where the file has a rate in the region's unit |
| distance | the median over the ceiling: the rate times the items, else the plan's estimate. 1 is at the ceiling |
| estimate ms, actual/est | the planner's estimate of the region for the case (`Plan.estimate_nanoseconds`, request 10) and the actual over it |
| unattributed | wall median minus the regions' medians: the regions and it add up to the wall median by construction. Negative when medians overlap |

**Ceilings.** The machine file (`src/bench/machine.zon`) holds the one
measured host rate the brief gives: ESpice's host LU on the reference
laptop, 0.4 ns per multiply-add pair (brief 2.2). No calibration tool has
run on any machine, so no model row exists and `evaluate` has no rate; the
runner reads the models' rows when a file has them (`ratesOf` in
`src/bench/measure.zig`). The plan's estimate prices `factor` and `solve`
from the same pair price and the analysis's `iterations_estimate` (11 for
an operating point), so a ratio away from 1 is a wrong price or a wrong
iteration count: compare the calls.

**The verdict line.** `weakest` names, among the regions holding at least a
tenth of wall time, the one with the largest share of wall time spent above
its ceiling: share x (1 - ceiling / median), a region with no ceiling
counting all its time. When every such region is at its ceiling, the
largest is named. Then the reading:

- **at its ceiling** (within 1.5x, since the rates are another machine's):
  the code runs as fast as the machine allows; **change the algorithm**.
- **far from its ceiling**: the algorithm is not the limit; **fix the code**.
- **no ceiling**: nothing measured says what the region could do; measure it.

It is set beside the region the research expected (`matches` or
`differs`). Notes follow: `largest` when the largest region is not the
weakest; `dense LU` when the named region is `factor` or `solve` under a
dense LU pin, saying whether the binding is an artefact of dense LU (n^3/3
pairs per factor whatever the circuit's structure) or the research's own
region that dense LU cannot distinguish (thick from thin); `failed` and no
weakest region when a lane did not complete, since the regions then time a
run cut short; `accounting` when unattributed time is above 5% of wall,
which brief 4.11 calls a bug in the accounting (section 4.3).

The TSV has one row per region that ran, in the regions' own order (so
rows line up between commits), then `unattributed` and `wall`, with `-`
for a value that does not exist. Calls and items are the columns to diff;
times move from run to run.

## 4. What the first report says

### 4.1 Under sparse LU: the thick case binds on the factor, the rest on first factors

This section was first written for dense LU, which held 56% to 99% of every
runnable case whatever the circuit (n^3/3 pairs per factor). Under sparse
LU (report in section 7) the thick case is the one the factor binds: 85% of
wall at 1.13 ns per pair, 2.8 times the laptop's host-LU rate, as the
research expects (50% to 76% and more on thick decks). The thin case's
factor is 47% at 16 ns per pair: its F is about 3 pairs per unknown, so the
per-column walk, not arithmetic, is what a pair costs. In the lane batches
(64 and 1,024 lanes of 27 unknowns) the factor is 52% to 54% because each
lane's first factor is a fresh pivoted one (DECISIONS K2), which allocates
its own structure; replays after it run at the rates of section 8.
The large ring's weakest region is now `symbolic` (30% of 12 ms: the layout,
the technique's system and the ordering, once per topology).

### 4.2 Linear elements are not restamped

In ngspice 21% to 29% of a thin post-layout deck goes to restamping the
extracted R and C every iteration (brief 2.2). Here `stamp_linear` runs once
per lane batch (1 call) and holds under 0.1% of the thin case: the
architecture's two value planes (DECISIONS L5) remove that cost. The
thin case's expected region differs for that reason.

### 4.3 Unattributed time on the smallest circuits

The first report had 5% to 15% of wall (3 to 6 us) in no region on circuits
of 13 to 27 unknowns: the lane batch's working planes, the copy-out after
the loop and the session's set-up and teardown. That was an accounting
fault (request 16); since the review every stage is the region of the data
it makes or frees (DECISIONS V4). What remains, 2% to 10% on circuits under
30 unknowns and under 0.1% from 453 up, is the probe's own clock reads:
it grows with the region calls, about 30 ns per call (1.5 us over 44 calls
on the 11-stage ring, 2.6 us over 70 calls on the slow-supply ring), and
no stage of the spine owns it. The `accounting` note no longer fires on a
runnable case (section 9).

### 4.4 The cold operating point of a deep chain climbs the ladder

Newton from zero puts every stage of the 200-stage chain into saturation at
its first step, and the Jacobian at that iterate is a lower bidiagonal with
gain 15 per stage. Before MOS limiting and the continuation ladder the
second iterate was called singular under dense LU, and under sparse LU the
step it gave carried the third iterate's devices to infinite values.

With SQL's `limit` (ngspice's `DEVfetlim` and `DEVlimvds`; DECISIONS C6)
plain Newton settles chains of up to about 140 stages, in about 0.7
iterations per stage (33 at 50, 85 at 120, 99 at 138): each iteration
carries the solution a stage and a half down the chain. The 200-stage chain
runs out of plain Newton's 100 iterations and converges on gmin stepping
(198 more, ngspice's dynamic schedule; DECISIONS C1) at the closed form of
`tests/fixtures/ladder.py` (section 10). Source stepping alone does not
carry it (960 iterations, then failed). ngspice 45.2 with MOS level 1
settles the same chain in 8 iterations: its INITJCT starts every MOSFET at
`vgs = vto`, which this core does not do (DECISIONS L8).

### 4.5 Device evaluation is cheap here

`evaluate` holds 0% to 9% of every case: the square-law model is a few
dozen operations against BSIM4's 1,384 (brief 2.4), so the research's
77-88% evaluate share will not show until a production model is in a
circuit. An evaluate share here is a lower bound.

## 5. Adding a case

One file in `bench/`; nothing else changes (the registry globs the
directory; `tests/bench.zig` compares the directory with the registry). The
contract (`src/registry/case.zig`, checked at compile time; a non-conforming
file fails with `bench/<file>.zig: missing declaration ...` or
`... has type ..., expected ...`):

```zig
pub const name = "my_case";                         // the file's stem
pub const row = "Post-layout, single run";          // the win-table row of brief 2.5
pub const Size = struct { stages: u32 };            // the case's own size parameters
pub const size: Size = .{ .stages = 101 };          // the size the bench runs
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit  // through the builder API
pub const analysis = .op;                           // a file of src/analysis/
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params  // one query per row
pub const expected_binding: probe.Region = .factor; // what the research says binds
pub const evidence = "brief 2.2: ...";              // what that rests on
pub const status: registry.case.Status = .runnable; // or .{ .gap = "the missing piece" }
```

The runner checks that `points` returns the parameter rows of `analysis`,
naming the file. Build the circuit from `src/bench/circuits/` (`chain`,
`ring`, `sram`, `counter`, `ladder`, `mesh`) or from the builder directly;
the same size must give the same circuit, bit for bit.

## 6. What the bench checks every time it runs

Each case runs once on a pool of one worker; its calls and items per region
are the counts every later run must reproduce, the warm-up and the five
timed runs on every worker. A count that moves stops the bench with
`error.CountsMoved`. A runnable case with a lane that does not complete
stops the bench with `error.IncompleteCase` once every case has written
its report (a known-gap case may fail its lanes). The count property is
also a test (`tests/bench.zig`: one run on 1 worker against one on 3),
which runs with the probe in under `zig build test -Dprobe=true`; with the
probe out the same suite checks, in one run per case, that the bench
refuses, that the spine compiled into the test binary holds no
`ledger.Recorded` symbol, and that every count is zero. The bench's cases
run at full size only here, in ReleaseFast; `zig build test` does not
repeat them in Debug (request 35).

## 7. The report under sparse LU

Run on 2026-12-19 on the bench's host: an unidentified cloud
"Intel(R) Xeon(R) Processor @ 2.30GHz", 2 cores (1 thread each, AVX-512),
L2 4 MiB, 8 GB of memory shared with two other builders; Linux; Zig 0.17.1;
`zig build bench -Dprobe -Doptimize=ReleaseFast`, no pin, at the commit that
made sparse LU the default. Runnable cases only; the known-gap cases print
their operating point's regions and are not named. Times on this host moved
by up to 1.45x between containers in the research (brief 2.0).

```
bench: 2 workers, fast build, machine file: the reference laptop's host LU rate (brief 2.2); no calibration run; 1 warm-up and 5 timed runs per case

cold_op_deep_chain  (Cold operating point; stages=200)
  runnable; queries 1, failed 1, Newton iterations at most 2; unknowns 204; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 0.130 ms, median of 5, spread 16.9% (0.115 to 0.137 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  symbolic          42.9%         1            805       69.092       0.0556   16.2%              -         -            -           -
  factor            18.6%         3              0            -       0.0241   16.6%          0.400         -       0.0000           -
  assemble          10.6%         3           3027        4.526       0.0137   25.3%              -         -            -           -
  evaluate           6.4%         7           1400        5.927       0.0083   23.1%              -         -            -           -
  solve              4.4%         3              3     1888.333       0.0057   23.5%              -     1.60x       0.0035        1.60
  stamp_linear       3.2%         1           1209        3.414       0.0041  132.3%              -         -            -           -
  converge           0.9%         3              3      408.333       0.0012   19.0%              -         -            -           -
  schedule           0.6%         1              1      752.000       0.0008   48.9%              -         -            -           -
  plan               0.1%         1              1      157.000       0.0002   78.3%              -         -            -           -
  unattributed      12.3%                                             0.0160
  weakest   not named: 1 of 1 lanes failed (at most 2 Newton iterations), so the regions time a run cut short; the failure is the weakest point | expected converge
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)
  evidence  brief 2.5 (win table, cold operating point): ngspice takes 291-390 iterations at 1,000 stages and 1,511 at 200 stages with a mid-rail input; brief 2.2 (round-4 oracle): the operating point is 26-30% of a 10k chain's run (193 iterations, gmin stepping); brief 4.11: cold operating point on a deep chain, converge and Newton iterations

ensemble_op  (Ensemble moments; stages=25 samples=1024)
  runnable; queries 1024, failed 0, Newton iterations at most 6; unknowns 27; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 18.217 ms, median of 5, spread 6.1% (17.750 to 18.858 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            52.0%         6         565248       16.767       9.4773    7.7%          0.400    41.92x       0.2073       45.73
  solve             18.1%         6           6144      536.030       3.2934    6.4%              -     5.80x       0.5677        5.80
  assemble          11.7%         6         798720        2.661       2.1255    6.6%              -         -            -           -
  evaluate           9.9%        13         332800        5.409       1.8000   15.5%              -         -            -           -
  converge           2.5%         6           6144       74.072       0.4551   11.2%              -         -            -           -
  stamp_linear       1.2%         1         158720        1.324       0.2101    8.1%              -         -            -           -
  schedule           1.0%         1           1024      171.712       0.1758   22.5%              -         -            -           -
  symbolic           0.2%         1            103      302.835       0.0312   14.2%              -         -            -           -
  plan               0.0%         1           1024        1.945       0.0020   36.4%              -         -            -           -
  unattributed       3.6%                                             0.6468
  weakest   factor: 52.0% of wall, 41.92x the machine file's rate: far from its ceiling, fix the code | expected solve: differs
  evidence  brief 4.11: an ensemble, schedule and solve; brief 2.5 (register item 4): B4 is multilevel Monte Carlo on a shared factor, where each sample is a solve on the nominal factor

postlayout_thick_dc  (Post-layout, single run; rows=64 columns=192)
  runnable; queries 1, failed 0, Newton iterations at most 7; unknowns 73731; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 1456.997 ms, median of 5, spread 3.4% (1425.604 to 1475.034 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            85.2%         7     1098398136        1.130    1240.8531    3.2%          0.400     2.82x     604.1190        2.05
  symbolic           9.8%         1         368133      388.572     143.0461    3.8%              -         -            -           -
  solve              2.8%         7              7  5828071.571      40.7965    6.4%              -     2.93x      13.9385        2.93
  assemble           1.3%         7        3093048        6.079      18.8013    7.6%              -         -            -           -
  evaluate           0.4%        15         541056       11.327       6.1285   30.5%              -         -            -           -
  converge           0.2%         7              7   326374.857       2.2846    7.5%              -         -            -           -
  stamp_linear       0.1%         1         540168        3.677       1.9861   11.2%              -         -            -           -
  schedule           0.0%         1              1     5278.000       0.0053   13.1%              -         -            -           -
  plan               0.0%         1              1     4994.000       0.0050   20.0%              -         -            -           -
  unattributed       0.2%                                             3.0908
  weakest   factor: 85.2% of wall, 2.82x the machine file's rate: far from its ceiling, fix the code | expected factor: matches
  evidence  brief 2.2: post-layout with dense fill, the host LU is at least 50-76% of wall (ESpice per-step-speed.md section 2); round-4 oracle: the factor is 62% of the transient on SRAM 10k; brief 4.11: post-layout thick, factor

postlayout_thin_dc  (Post-layout, single run; stages=6667 segments=10)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 73339; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 70.080 ms, median of 5, spread 3.0% (69.724 to 71.832 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            46.8%         6        1993502       16.442      32.7764    3.2%          0.400    41.10x       0.7920       41.38
  symbolic          25.4%         1         226681       78.461      17.7857    6.0%              -         -            -           -
  solve              9.8%         6              6  1139396.000       6.8364    4.9%              -     4.66x       1.4667        4.66
  assemble           9.3%         6        1800120        3.624       6.5229    5.8%              -         -            -           -
  evaluate           2.6%        13          86671       20.663       1.7909   17.3%              -         -            -           -
  stamp_linear       1.8%         1         373357        3.329       1.2428    7.2%              -         -            -           -
  converge           1.2%         6              6   140717.667       0.8443   13.5%              -         -            -           -
  schedule           0.0%         1              1     4732.000       0.0047   39.5%              -         -            -           -
  plan               0.0%         1              1     2712.000       0.0027   29.9%              -         -            -           -
  unattributed       3.2%                                             2.2737
  weakest   factor: 46.8% of wall, 41.10x the machine file's rate: far from its ceiling, fix the code | expected stamp_linear: differs
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): on thin decks (chain, ring) factor plus solve is 20-23% and 21-29% goes to restamping extracted R and C every iteration; brief 4.11: post-layout thin, stamp-linear and assemble

prelayout_single_large  (Pre-layout, single circuit; stages=10001)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 10003; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 11.489 ms, median of 5, spread 9.1% (11.219 to 12.262 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  symbolic          29.5%         1          40007       84.775       3.3916    4.3%              -         -            -           -
  factor            24.4%         6         240000       11.661       2.7987    6.8%          0.400    29.15x       0.0880       31.80
  evaluate          16.2%        13         130013       14.297       1.8587   36.4%              -         -            -           -
  assemble          14.5%         6         300060        5.554       1.6666   45.5%              -         -            -           -
  solve              8.2%         6              6   156168.500       0.9370    3.0%              -     4.26x       0.2200        4.26
  stamp_linear       1.7%         1          60011        3.196       0.1918   22.7%              -         -            -           -
  converge           1.4%         6              6    26563.500       0.1594   38.1%              -         -            -           -
  schedule           0.0%         1              1     1788.000       0.0018   66.3%              -         -            -           -
  plan               0.0%         1              1      771.000       0.0008   48.6%              -         -            -           -
  unattributed       4.2%                                             0.4825
  weakest   symbolic: 29.5% of wall, no ceiling to compare against: measure its rate | expected evaluate: differs
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is 77-81% of the pre-layout transient at 10k transistors; brief 4.11: pre-layout single at 10k, evaluate

prelayout_single_small  (Pre-layout, single circuit; stages=25)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 27; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 0.037 ms, median of 5, spread 105.9% (0.035 to 0.075 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  symbolic          31.1%         1            103      111.913       0.0115   16.3%              -         -            -           -
  factor            26.1%         6            552       17.551       0.0097    9.5%          0.400    43.88x       0.0002       47.87
  assemble           9.1%         6            780        4.331       0.0034    7.3%              -         -            -           -
  evaluate           7.9%        13            325        9.052       0.0029    9.0%              -         -            -           -
  solve              7.6%         6              6      467.167       0.0028 1254.7%              -     5.06x       0.0006        5.06
  schedule           1.9%         1              1      720.000       0.0007   32.6%              -         -            -           -
  stamp_linear       1.9%         1            155        4.426       0.0007   47.8%              -         -            -           -
  converge           1.4%         6              6       85.833       0.0005    9.3%              -         -            -           -
  plan               0.4%         1              1      148.000       0.0001   62.2%              -         -            -           -
  unattributed      12.5%                                             0.0046
  weakest   symbolic: 31.1% of wall, no ceiling to compare against: measure its rate | expected evaluate: differs
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is 83-88% of the pre-layout transient at 1k transistors and 77-81% at 10k; brief 4.11: pre-layout single, evaluate

prelayout_sweep  (Pre-layout sweeps; stages=25 points=64)
  runnable; queries 64, failed 0, Newton iterations at most 6; unknowns 27; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 0.841 ms, median of 5, spread 10.1% (0.797 to 0.882 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            54.0%         6          35328       12.858       0.4542   13.9%          0.400    32.14x       0.0130       35.07
  assemble          24.5%         6          49920        4.123       0.2058    8.2%              -         -            -           -
  solve             10.3%         6            384      224.792       0.0863    9.9%              -     2.43x       0.0355        2.43
  evaluate           3.9%        13          20800        1.567       0.0326   13.3%              -         -            -           -
  symbolic           1.8%         1            103      143.583       0.0148    7.4%              -         -            -           -
  converge           0.9%         6            384       20.180       0.0077   25.4%              -         -            -           -
  schedule           0.9%         1             64      115.719       0.0074   15.6%              -         -            -           -
  stamp_linear       0.6%         1           9920        0.508       0.0050   22.1%              -         -            -           -
  plan               0.0%         1             64        6.094       0.0004   29.2%              -         -            -           -
  unattributed       3.2%                                             0.0270
  weakest   factor: 54.0% of wall, 32.14x the machine file's rate: far from its ceiling, fix the code | expected evaluate: differs
  evidence  brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single circuit's stages once per batch with the lanes as the inner axis, so it is expected to bind where the single circuit binds: evaluate (brief 2.2, 77-88% on ngspice). Argued, not measured
```

The TSV rows of one case:

```
case	region	calls	items	median_ns	min_ns	max_ns	ns_per_item	share	rate_ns_per_item	ceiling_distance	estimate_ns	actual_over_estimate
postlayout_thick_dc	plan	1	1	4994	4626	5625	4994.0000	0.0000	-	-	-	-
postlayout_thick_dc	schedule	1	1	5278	5254	5943	5278.0000	0.0000	-	-	-	-
postlayout_thick_dc	symbolic	1	368133	143046113	140746438	146191131	388.5718	0.0982	-	-	-	-
postlayout_thick_dc	stamp_linear	1	540168	1986122	1812240	2033764	3.6769	0.0014	-	-	-	-
postlayout_thick_dc	evaluate	15	541056	6128512	5680070	7547924	11.3269	0.0042	-	-	-	-
postlayout_thick_dc	assemble	7	3093048	18801328	18710468	20139121	6.0786	0.0129	-	-	-	-
postlayout_thick_dc	factor	7	1098398136	1240853058	1212022631	1252269944	1.1297	0.8517	0.4000	2.824	604118975	2.054
postlayout_thick_dc	solve	7	7	40796501	39106806	41737942	5828071.5714	0.0280	-	2.927	13938536	2.927
postlayout_thick_dc	converge	7	7	2284624	2178125	2349203	326374.8571	0.0016	-	-	-	-
postlayout_thick_dc	unattributed	-	-	3090750	-	-	-	0.0021	-	-	-	-
postlayout_thick_dc	wall	-	-	1456997280	1425603890	1475033773	-	1.0000	-	-	-	-
```

## 8. The sparse LU on this machine

Measured on the same host with a scratch program over the solver module
alone (`sparse_lu.Symbolic.init`, `factor`, `solve`; one worker; the best of
seven replays): an RC mesh (a k by k grid of 1 mS resistors, a 0.1 mS shunt
per node, a grounded source at a corner) and a chain of resistor-load
stages at a gain of 2 on one supply node, each at three sizes. `first` is
the first `factor`, which gives every lane a fresh pivoted factor; `replay`
the later ones. ESpice's host LU runs 0.4 to 0.8 ns per pair on an
i9-14900HX core (brief 2.2).

| Case | n | nnz(L+U) | F (pairs) | depth | symbolic | first, 1 lane | replay, 1 lane, width 1 | replay, 4 lanes, width 1 | replay, 4 lanes, width 4 | solve, 1 lane |
|---|---|---|---|---|---|---|---|---|---|---|
| mesh 32 x 32 | 1,025 | 22,774 | 212,742 | 112 | 0.69 ms | 1.30 ms | 0.17 ms, 0.81 ns/pair | 0.78 ms, 0.91 ns/pair-lane | 0.28 ms, 0.33 ns/pair-lane | 0.017 ms |
| mesh 100 x 100 | 10,001 | 379,458 | 10,375,008 | 512 | 11.3 ms | 41.7 ms | 7.7 ms, 0.74 ns/pair | 44.1 ms, 1.06 | 14.9 ms, 0.36 | 0.36 ms |
| mesh 316 x 316 | 99,857 | 5,944,024 | 462,389,209 | 1,828 | 271 ms | 1,822 ms | 412 ms, 0.89 ns/pair | 2,783 ms, 1.50 | 875 ms, 0.47 | 6.1 ms |
| chain, 1,000 stages | 1,004 | 4,005 | 0 | 1,002 | 0.05 ms | 0.07 ms | 0.012 ms, 3.0 ns/entry | 0.051 ms | 0.012 ms, 0.75 ns/entry-lane | 0.008 ms |
| chain, 10,000 stages | 10,004 | 40,005 | 0 | 10,002 | 0.65 ms | 1.03 ms | 0.12 ms, 3.0 ns/entry | 0.61 ms | 0.15 ms, 0.93 ns/entry-lane | 0.079 ms |
| chain, 100,000 stages | 100,004 | 400,005 | 0 | 100,002 | 7.6 ms | 10.9 ms | 1.29 ms, 3.2 ns/entry | 7.97 ms | 2.29 ms, 1.43 ns/entry-lane | 0.91 ms |

On one lane the replay runs at 0.74 to 0.89 ns per pair, the upper end of
ESpice's laptop range on a slower, shared core. Four lanes at width 4 run at
0.33 to 0.47 ns per pair-lane, 2.8 to 3.2 times the same four lanes at
width 1. The chain has no fill (F = 0: the leading block takes the
supply's branch first, and minimum degree eliminates the chain from its
ends), so its replay is a scatter and a division per entry. The first
factor costs 4 to 9 replays (it searches pivots and allocates each lane's
structure). Four lanes of the 100k mesh at width 1 hold 190 MB of factor
values and run memory-bound (1.50 ns/pair-lane).

## 9. Before and after the review

Same host as section 7 (2 cores shared with nothing else running), every
case, `zig build bench -Dprobe` at the review's last commit against
`zig build bench -Dprobe -Doptimize=ReleaseFast` at the commit it started
from (a94c409). Medians of five; times on this host move by 10% between
runs (`postlayout_thick_dc` measured 1,456, 1,580, 1,378 and 1,378 ms of
wall in four runs of the same code; its calls and items did not move).

| Case | Wall before, ms | Wall after, ms | Factor before, ms | Factor after, ms | Unattributed before | after | Weakest after |
|---|---|---|---|---|---|---|---|
| `cold_op_deep_chain` | 0.121 | 0.108 | 0.020 | 0.021 | 15.8% | 2.1% | none (fails) |
| `ensemble_op` | 17.73 | 14.54 | 9.31 | 6.53 | 4.2% | 0.2% | factor |
| `mixed_signal_counter` | 0.088 | 0.089 | 0.031 | 0.033 | 8.6% | 6.0% | none (gap) |
| `noise_one_instant` | 0.023 | 0.024 | 0.005 | 0.006 | 12.3% | 6.2% | none (gap) |
| `periodic_steady_state` | 0.021 | 0.023 | 0.005 | 0.005 | 16.0% | 5.9% | none (gap) |
| `postlayout_thick_dc` | 1,455.9 | 1,377.9 | 1,246.6 | 1,184.8 | 0.1% | 0.0% | factor |
| `postlayout_thin_dc` | 79.24 | 77.08 | 39.43 | 39.50 | 3.2% | 0.0% | factor |
| `prelayout_single_large` | 11.65 | 11.55 | 2.99 | 2.93 | 3.4% | 0.0% | symbolic |
| `prelayout_single_small` | 0.038 | 0.036 | 0.011 | 0.010 | 10.9% | 4.2% | symbolic |
| `prelayout_sweep` | 0.851 | 0.712 | 0.456 | 0.301 | 3.7% | 0.9% | factor |
| `two_time_scales` | 0.028 | 0.029 | 0.007 | 0.008 | 14.7% | 9.7% | none (gap) |

Two changes moved time. The lane batches' first factors replay on trial
(DECISIONS K10): `ensemble_op` 18% less wall, its factor 30% less;
`prelayout_sweep` 16% less wall. The accounting (V4) moved time out of
`unattributed` into `schedule` and `output` without moving the wall.
Everything else is inside the host's noise. The thick case's factor is
2.7 times the laptop's rate and binds as the research says; the large
ring's weakest region is still `symbolic` (30% of 12 ms).

## 10. The deep chain on the ladder

Same host as section 7, `zig build bench -Dprobe -Dcase=cold_op_deep_chain`
at the commit that closed the known gaps `continuation_ladder` and
`deep_chain_cold_start`. The whole bench ran in the same session with every
runnable case complete; the rings now take 5 Newton iterations where they
took 6 (MOS limiting), and `ensemble_op` 12.9 ms of wall where it took 14.5.

```
cold_op_deep_chain  (Cold operating point; stages=200)
  runnable; queries 1, failed 0, Newton iterations at most 298; unknowns 204; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 3.745 ms, median of 5, spread 4.7% (3.690 to 3.865 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          23.9%       494         379474        2.362       0.8965    5.7%              -         -            -           -
  evaluate          23.9%       597         119400        7.500       0.8955   17.5%              -         -            -           -
  factor            21.3%       298              0            -       0.7989    3.2%          0.400         -       0.0000           -
  solve             14.3%       298            298     1791.987       0.5340    7.8%              -   150.77x       0.0035      150.77
  converge          12.3%       298            298     1551.201       0.4623    7.4%              -         -            -           -
  symbolic           1.4%         1            805       67.278       0.0542   13.9%              -         -            -           -
  output             0.2%         2           3264        2.866       0.0094    4.2%              -         -            -           -
  schedule           0.2%         2              2     3075.000       0.0062   72.9%              -         -            -           -
  stamp_linear       0.1%         1           1209        2.425       0.0029   63.6%              -         -            -           -
  plan               0.0%         1              1      338.000       0.0003   69.8%              -         -            -           -
  unattributed       2.3%                                             0.0845
  weakest   assemble: 23.9% of wall, no ceiling to compare against: measure its rate | expected converge: differs
```

How to read it: 298 Newton iterations, 100 of plain Newton and 198 on gmin
stepping's rungs. `assemble` has 494 calls: the technique's assembly every
iteration and the homotopy load (the diagonal gmin) on the 196 that ran a
rung. `converge` counts the lanes' iterations (298) and holds the
acceptance test and the ladder's step; at 1.5 us per iteration it is 12%
of wall. `factor` counts no pairs: the chain's Jacobian is triangular under
its order, so the replay has no update to do. No region has a measured
ceiling but `factor` and `solve`; the research expected `converge` to bind,
and here the cost is spread over assemble, evaluate and factor, each a
quarter of wall, because the ladder costs iterations, not per-iteration
work.


## 11. The production models: BSIM4

Intel Xeon @ 2.30 GHz, 2 cores shared with one other builder, 2026-12-20,
`zig build bench -Dprobe` at 3cfd885 (`-Dmodels=default`). The four cases
run the production `bsim4va` (DECISIONS M1 to M12) on the round-4 deck's
cards. Every region's calls and items are exact; times move by about 10%
between runs on this host.

```
prelayout_bsim4_small  (Pre-layout, single circuit; stages=50)
  runnable; queries 1, failed 0, Newton iterations at most 61; unknowns 54; linear sparse_lu, width w4, workers 2
  wall 8.055 ms, median of 5, spread 2.6% (7.945 to 8.153 ms)
  region            share     calls          items      ns/item    median ms  spread
  evaluate          86.7%       122           6100     1144.519       6.9816    3.3%
  assemble           4.8%       118          24960       15.382       0.3839    6.7%
  symbolic           3.2%         1            258      996.581       0.2571    5.4%
  converge           3.1%        61             58     4369.586       0.2534   10.8%
  factor             1.2%        61           6014       16.376       0.0985    7.8%
  solve              0.5%        61             61      713.590       0.0435    5.3%
  weakest   evaluate: 86.7% of wall | expected evaluate: matches

prelayout_bsim4_large  (Pre-layout, single circuit; stages=5000)
  runnable; queries 1, failed 0, Newton iterations at most 170; unknowns 5004; linear sparse_lu, width w4, workers 2
  wall 2638.381 ms, median of 5, spread 3.9% (2587.893 to 2690.359 ms)
  region            share     calls          items      ns/item    median ms  spread
  evaluate          84.3%       340        1700000     1308.378    2224.2434    4.3%
  assemble           9.0%       335        6752700       35.168     237.4781    3.8%
  converge           3.7%       170            164   598689.439      98.1851    9.5%
  symbolic           1.6%         1          25008     1643.998      41.1131    2.7%
  factor             0.7%       170        1709658       11.562      19.7674    5.8%
  solve              0.4%       170            170    66180.082      11.2506    3.3%
  weakest   evaluate: 84.3% of wall | expected evaluate: matches

prelayout_bsim4_sweep  (Pre-layout sweeps; stages=50 points=64)
  runnable; queries 64, failed 0, Newton iterations at most 61; unknowns 54; linear sparse_lu, width w4, workers 2
  wall 682.117 ms, median of 5, spread 19.6% (598.133 to 731.492 ms)
  region            share     calls          items      ns/item    median ms  spread
  evaluate          92.3%       122         390400     1613.110     629.7582   17.8%
  assemble           4.4%       118        1586416       18.758      29.7583   44.4%
  converge           2.3%        61           3606     4407.189      15.8923   44.5%
  factor             0.7%        61         378785       11.756       4.4530   24.4%
  solve              0.1%        61           3904      249.896       0.9756   14.1%
  weakest   evaluate: 92.3% of wall | expected evaluate: matches

postlayout_bsim4_dc  (Post-layout, single run; stages=500 segments=10)
  runnable; queries 1, Newton iterations 146; unknowns 5494 (from the TSV: the table was interleaved)
  wall 239.697 ms, median of 5
  region            share     calls          items      ns/item    median ms
  evaluate          70.4%       292         146000     1155.163     168.654
  assemble          14.6%       287        5048364        6.955      35.110
  factor             5.5%       146        1613766        8.207      13.244
  solve              3.9%       146            146    63254.110       9.235
  converge           2.7%       146            143    45918.566       6.566
  symbolic           1.7%         1          18476      218.003       4.028
  weakest   evaluate: 70.4% of wall | expected evaluate: matches
```

Rows under 0.2% (plan, schedule, output, stamp_linear, unattributed) are
cut; the TSV has them. How to read it: one `evaluate` item is one BSIM4
instance at one lane, 1.1 to 1.6 us here, which is one call into the
model's library (DECISIONS M7: one point per call at any lane width, so the
sweep's 64 lanes cost 64 calls per instance and gain nothing from the
width). The research measured device evaluation at 83 to 88% of ngspice's
pre-layout transient at 1k transistors; the operating point here gives 84
to 92% and the same binding region. With wires the share falls to 70% and
`assemble` (the RC stamps, 5 million items) takes 15%. No region has a
ceiling in the machine file but `factor` and `solve`, so the distance
column says nothing about evaluation yet; a measured per-point rate of the
library would give it one.

**Before the collapse.** The first mapping kept a BSIM4 instance's 18
unknowns (14 internal) and pinned the dropped branch flows at `x = 0`
(DECISIONS M8). Same cases, same host, the large chain at 1,000 stages:

| Case | Unknowns before | Wall before, ms | Factor share before | Unknowns after | Wall after, ms | Factor share after |
|---|---|---|---|---|---|---|
| `prelayout_bsim4_small` | 1,454 | 19.3 | 31.5% | 54 | 8.1 | 1.2% |
| `prelayout_bsim4_large` (1,000 stages) | 29,004 | 1,044 | 45.6% | 1,004 (5,004 at 5,000 stages) | (2,638 at 5,000 stages) | 0.7% |
| `prelayout_bsim4_sweep` | 1,454 x 64 | 1,807 | 38.3% | 54 x 64 | 682 | 0.7% |
| `postlayout_bsim4_dc` | 19,494 | 371 | (evaluate 38%) | 5,494 | 240 | 5.5% |

The collapse moved the binding region from `factor` to `evaluate`, where
the research puts it, and let the large case grow to the deck's 10k
transistors in under 3 s.

**Build time.** Same host, nothing else building:

| Command | Cold (no `.zig-cache`) | Warm, no change |
|---|---|---|
| `zig build` | 586 s | 0.7 s |
| `zig build test` (after `zig build`) | 68 s | 2.3 s |
| `zig build bench -Dprobe` (after both; most of it is the run) | 35 s | 35 s |

The cold `zig build` holds the one-time compile of the `vera` executable
(about 290 s, ReleaseFast) and the four model libraries. Each library,
ReleaseFast, alone: `diode` 1.0 s, `mos1` 1.3 s, `psp103` 33.5 s,
`bsim4va` 18.2 s (and `gummel_poon`, not in the default, 1.4 s). An edit
to `src/device/vera_map.zig` rebuilds all four: `zig build test` then took
99 s. An edit anywhere else rebuilds none of them. `zig build check
-Dmodels=all` (48 libraries) took 395 s from a cache holding the default
four.

**Which models build.** `python3 -I tools/survey_models.py VERA ZIG
CONTRACT` generates each of the 86 models ESpice `main` builds with the
build's flags and compiles its library under the mapping file (Debug, the
quickest full compile):

- All 86 generate on Zig 0.17.1 with VerA 0.23.0 (21.7 s in all).
- 50 compile under the mapping (0.4 to 2.9 s each in Debug, about 100 s in all):
  asmesd, asmesd_dio, b3soidd, b3soifd, bsim1, bsim2, bsim3, bsim4va,
  bsource, bsource_i, bsource_q, capacitor, cccs, ccvs, diode, diode_cmc,
  gummel_poon, hfet1, hfet2, hicumL0, hicumL2_va, inductor, isource, jfet,
  jfet2, juncap200, kinduc, l_utsoi, mes, mesa, mextram, mextram_t, mos1,
  mos2, mos3, mos6, mos9, psp103, psp103_nqs, psp103t, psp104, psp104_nqs,
  psp104t, r2_cmc, resistor, vbic13_4t, vccs, vcvs, vdmos, vsource.
  `-Dmodels=all` builds these less the NQS PSPs (request 30).
- 17 declare `setupInstance` (first error: ``<model>: `setupInstance` is
  not mapped``): bsimbulk, bsimcmg, bsimimg, bsimsoi_va, coupled_ltra,
  coupled_ltra3, coupled_ltra4, hisim2_va, hisimhv_va, hisimsoi,
  hisimsotb, lossy_tline, ltra, mosvar, mvsg, r3_cmc, txl.
- 18 remember a field the core's `f64` state cannot hold exactly (first
  error: `an integer field wider than 53 bits is not mapped` or `a field of
  type [N]f64 is not mapped`): coupled_tlines, cswitch, sparam_1 to 4,
  tline, vccs_delay, vccs_laplace, vccs_pole, vcvs_delay, vcvs_laplace,
  vcvs_pole, vswitch, wline_1 to 4.
- `asmhemt` has more than 64 charge sites, a core device's limit (`more
  unknowns or charge sites than a core device holds`).

## 12. The transient cases

Same host as section 7 (2 cores), `zig build bench -Dprobe` on the branch
`transient` at the commit that made the transient cases runnable; the whole
bench ran, every case complete. Four cases run the transient: three new
(`tran_prelayout_single`, `tran_prelayout_sweep`, `tran_postlayout_thin`)
and `two_time_scales`, which ran only its operating point while the loop
was a known gap. Each starts from the ring kicked one disagreement away
from a logic state (`circuits.kicked`: ngspice's `uic` with every unknown
given), so the ring switches at once, and runs on ngspice's step control
with a print step of 10 ps, which is also the longest step: the rings take
about 2,000 steps in 20 ns and the thin ring about 100 in 1 ns, two Newton
iterations a step. The single-circuit transient is a 333-stage ring, not
the 25-stage one, and `two_time_scales` grew from 11 to 101 stages: on 27
or 14 unknowns a step's work is near the probe's own clock reads (about
30 ns a region call, section 4.3; the 25-stage ring measured 8.8%
unattributed, above the 5% line).

```
tran_prelayout_single  (Pre-layout, single circuit; stages=333)
  runnable; queries 1, failed 0, Newton iterations at most 4127; unknowns 335; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 124.344 ms, median of 5, spread 3.4% (124.060 to 128.247 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          23.6%      6134       10993616        2.672      29.3759    3.7%              -         -            -           -
  factor            17.9%      4127        2740992        8.142      22.3182    4.0%          0.400    20.36x       0.0797      280.10
  evaluate          17.8%      8257        2749581        8.065      22.1748    4.6%              -         -            -           -
  step_control      10.0%      6021           6021     2064.357      12.4295    2.5%              -         -            -           -
  solve              9.6%      4127           4127     2895.683      11.9505    2.8%              -    59.78x       0.1999       59.78
  converge           8.1%      4127           4127     2437.630      10.0601    6.9%              -         -            -           -
  commit_snapshot    7.9%      2007       43030080        0.229       9.8719    3.3%              -         -            -           -
  output             3.4%      2010        5402864        0.788       4.2560   13.2%              -         -            -           -
  symbolic           0.2%         1           1335      154.472       0.2062   21.6%              -         -            -           -
  stamp_linear       0.1%      2008          15025        8.564       0.1287   55.4%              -         -            -           -
  schedule           0.0%         2              2     9676.000       0.0194   53.7%              -         -            -           -
  plan               0.0%         1              1     4646.000       0.0046   89.2%              -         -            -           -
  unattributed       1.2%                                             1.5481
  weakest   assemble: 23.6% of wall, no ceiling to compare against: measure its rate | expected evaluate: differs

tran_prelayout_sweep  (Pre-layout sweeps; stages=25 points=64)
  runnable; queries 64, failed 0, Newton iterations at most 4309; unknowns 27; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 322.836 ms, median of 5, spread 6.4% (318.816 to 339.569 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  evaluate          20.6%     11613       18580800        3.582      66.5507    5.7%              -         -            -           -
  assemble          20.3%      7812       74552832        0.878      65.4312   13.0%              -         -            -           -
  factor            15.0%      5805       17089966        2.835      48.4446   13.9%          0.400     7.09x       0.3533      137.13
  converge          12.6%      5805         260578      156.411      40.7572    2.3%              -         -            -           -
  step_control       9.8%      6021         385344       82.037      31.6124    5.7%              -         -            -           -
  solve              8.2%      5805         371520       71.259      26.4742   13.3%              -    27.36x       0.9677       27.36
  output             8.1%      2010       28814336        0.907      26.1424   19.4%              -         -            -           -
  commit_snapshot    4.8%      2007      221958144        0.070      15.5599   10.5%              -         -            -           -
  stamp_linear       0.1%      2008         192832        1.635       0.3154   23.9%              -         -            -           -
  symbolic           0.0%         1            103      374.117       0.0385   15.8%              -         -            -           -
  schedule           0.0%         2            128      278.664       0.0357   16.4%              -         -            -           -
  plan               0.0%         1             64       75.047       0.0048   23.8%              -         -            -           -
  unattributed       0.5%                                             1.4696
  weakest   evaluate: 20.6% of wall, no ceiling to compare against: measure its rate | expected evaluate: matches

two_time_scales  (Widely separated time scales; stages=101)
  runnable; queries 1, failed 0, Newton iterations at most 4117; unknowns 104; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 43.089 ms, median of 5, spread 2.0% (42.892 to 43.760 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          22.1%      6124        3381696        2.814       9.5154    1.9%              -         -            -           -
  factor            20.6%      4117        1651318        5.368       8.8636    1.8%          0.400    13.42x       0.0481      184.20
  evaluate          17.1%      8237         831937        8.840       7.3542    1.5%              -         -            -           -
  step_control       9.8%      6021           6021      701.724       4.2251    2.8%              -         -            -           -
  solve              9.1%      4117           4117      955.429       3.9335   15.9%              -    64.40x       0.0611       64.40
  commit_snapshot    8.1%      2007       13358592        0.260       3.4752    2.3%              -         -            -           -
  converge           7.5%      4117           4117      788.356       3.2457    2.6%              -         -            -           -
  output             2.2%      2010        1688384        0.572       0.9654   14.2%              -         -            -           -
  stamp_linear       0.2%      2008           6007       16.187       0.0972    4.7%              -         -            -           -
  symbolic           0.2%         1            410      236.973       0.0972   45.5%              -         -            -           -
  schedule           0.0%         2              2     7412.500       0.0148   62.5%              -         -            -           -
  plan               0.0%         1              1     2908.000       0.0029   63.4%              -         -            -           -
  unattributed       3.0%                                             1.2987
  weakest   assemble: 22.1% of wall, no ceiling to compare against: measure its rate | expected step_control: differs

tran_postlayout_thin  (Post-layout, single run; stages=6667 segments=10)
  runnable; queries 1, failed 0, Newton iterations at most 214; unknowns 73339; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 2021.653 ms, median of 5, spread 19.4% (1815.860 to 2207.283 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            37.0%       214       38701290       19.304     747.0846   28.5%          0.400    48.26x      21.6007       34.59
  assemble          26.3%       321      111287490        4.776     531.4868   13.1%              -         -            -           -
  commit_snapshot    9.8%       107      502225472        0.394     197.7081   13.5%              -         -            -           -
  step_control       9.5%       321            321   597837.146     191.9057   11.3%              -         -            -           -
  solve              8.6%       214            214   809273.201     173.1845   14.7%              -     4.33x      40.0020        4.33
  converge           2.7%       214            214   257241.991      55.0498   36.3%              -         -            -           -
  evaluate           2.3%       431        2873477       16.458      47.2913   25.4%              -         -            -           -
  output             2.2%       110       64539184        0.679      43.8464   10.9%              -         -            -           -
  symbolic           1.4%         1         226681      126.559      28.6886    7.6%              -         -            -           -
  stamp_linear       0.3%       108        2260251        2.476       5.5959   12.5%              -         -            -           -
  schedule           0.0%         2              2   173747.000       0.3475   33.9%              -         -            -           -
  plan               0.0%         1              1     5422.000       0.0054   31.9%              -         -            -           -
  unattributed      -0.0%                                            -0.5416
  weakest   factor: 37.0% of wall, 48.26x the machine file's rate: far from its ceiling, fix the code | expected stamp_linear: differs
```

How to read them. On the rings `assemble` binds (22-24% of wall), ahead of
`evaluate` and `factor`. Its calls are every iteration's assembly (4,127
on the single ring) and every attempt's history (2,007): per iteration it
adds the step-size plane `J_step = G + w C` to the devices' `G` and `w C`
stamps, multiplies `J_step` by the iterate and forms the residual
`J_step x + offset + f + w q + history` (four reductions, a sparse product,
two maps and a scatter; `charge_flux_mna.assembleTransient`). The research expected
`evaluate` (83-88% on ngspice with BSIM4), which these five-line models
cannot show. `step_control`
(9.5-10%) and `commit_snapshot` (5-10%) are the loop's own cost: the
bound per row and the past moved plane by plane on every accepted step.
The sweep binds on `evaluate`, as argued: 64 lanes a pass make the
per-call costs small beside the per-lane work. `two_time_scales` binds on
`assemble`, not on `step_control` as the research expected: at ngspice's
rules the longest step (the print step) caps every step, so the rings
never reach the steps their truncation bound allows and the envelope's
time scale never shows in 20 ns. The thin ring binds on `factor` (37%,
48x the machine file's rate), as its operating point does; `stamp_linear`
is 0.3% because the step-size plane is restamped only when the step size
changes (section 4.2), where ngspice restamps every iteration.

## 13. The small-signal cases

Same host as section 7 (2 cores), `zig build bench -Dprobe -Dcase=<name>`
on the branch `smallsignal`: `dc_sweep` and `ac_sweep` on the code of
b4f12ee (the sweep's order, SS3), with nothing else running;
`noise_one_instant` at fe37929, with another builder's tests on both
cores (its spreads show it). A rerun of all three at fe37929 under that
load gave the same calls and items, `ac_sweep` at 16.7 ms of wall (spread
50%) and `dc_sweep` at 0.553 ms. Two cases are new: `dc_sweep` (a `dc`
analysis, its 64 points as lanes of one operating-point batch) and
`ac_sweep` (an `ac` analysis, 101 frequencies as lanes of one complex
factor). `noise_one_instant` now runs plain noise at its operating point in
A6's place (A6's backward sweep is built; the transient records no
trajectory for it, request 32). A small-signal case's query depends on an
operating point, so its ledger has a row for each (`ledgerRows`) and its
regions are both queries' summed.

```
dc_sweep  (Pre-layout sweeps; stages=25 points=64)
  runnable; queries 1, failed 0, Newton iterations at most 319; unknowns 27; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 0.507 ms, median of 5, spread 14.0% (0.503 to 0.573 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            47.6%         5          26542        9.103       0.2416   18.6%          0.400    22.76x       0.0002     1193.79
  solve             14.3%         5            320      226.816       0.0726   35.7%              -   130.92x       0.0006      130.92
  evaluate          11.2%        11          17600        3.219       0.0567    7.4%              -         -            -           -
  assemble           8.0%         5          41600        0.981       0.0408   10.6%              -         -            -           -
  converge           7.0%         5            319      110.718       0.0353   58.5%              -         -            -           -
  symbolic           3.2%         1            103      159.922       0.0165   49.5%              -         -            -           -
  schedule           1.1%         2             65       83.985       0.0055   59.5%              -         -            -           -
  output             1.0%         2          14552        0.366       0.0053  108.9%              -         -            -           -
  stamp_linear       0.6%         1          11648        0.280       0.0033   21.3%              -         -            -           -
  plan               0.1%         1              1      305.000       0.0003  137.7%              -         -            -           -
  unattributed       5.8%                                             0.0297
  weakest   factor: 47.6% of wall, 22.76x the machine file's rate: far from its ceiling, fix the code | expected evaluate: differs
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)
  evidence  brief 2.5 (pre-layout sweeps: incumbent lanes on the host) and 2.2 (evaluation is 77-88% of ngspice's time on pre-layout circuits); a sweep's points are one lane batch of operating points, the stages of prelayout_sweep in one query. Argued, not measured

ac_sweep  (Pre-layout sweeps; stages=101 segments=10 per_decade=20)
  runnable; queries 1, failed 0, Newton iterations at most 0; unknowns 1113; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 11.950 ms, median of 5, spread 5.7% (11.603 to 12.281 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            58.7%         7         331701       21.136       7.0109    5.6%          0.400    52.84x       0.0000           -
  solve             23.2%         6            106    26194.132       2.7766   16.7%              -         -       0.0000           -
  assemble           7.7%         8         487961        1.880       0.9176    8.1%              -         -            -           -
  output             6.4%         3        1818032        0.420       0.7635   26.1%              -         -            -           -
  symbolic           2.9%         1           3437      101.093       0.3475   14.2%              -         -            -           -
  stamp_linear       0.3%         2          13548        2.856       0.0387   15.1%              -         -            -           -
  schedule           0.3%         4            105      315.571       0.0331   25.1%              -         -            -           -
  evaluate           0.2%        14           1414       14.296       0.0202   12.8%              -         -            -           -
  converge           0.1%         5              5     2725.000       0.0136    9.9%              -         -            -           -
  plan               0.0%         2              2     1803.000       0.0036   27.1%              -         -            -           -
  unattributed       0.2%                                             0.0246
  weakest   factor: 58.7% of wall, 52.84x the machine file's rate: far from its ceiling, fix the code | expected factor: matches
  evidence  circuit-sim-by-hand analyses/04 section 6: a sweep costs N_f complex LUs on the DC pattern plus one solve each, and the linearisation is done once; brief 2.5: AC lanes are bound on the host. Argued, not measured

noise_one_instant  (Noise at one instant; stages=11)
  known gap; queries 1, failed 0, Newton iterations at most 0; unknowns 13; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 0.103 ms, median of 5, spread 351.9% (0.072 to 0.435 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            31.2%         7           1343       23.941       0.0322 1039.8%          0.400    59.85x       0.0000           -
  symbolic           9.1%         1             47      200.574       0.0094  139.2%              -         -            -           -
  output             8.6%         3          11224        0.788       0.0088  149.6%              -         -            -           -
  solve              6.0%         6             56      110.054       0.0062  180.5%              -         -       0.0000           -
  schedule           5.0%         4             55       94.436       0.0052  181.3%              -         -            -           -
  assemble           3.0%         8           3431        0.892       0.0031  147.6%              -         -            -           -
  evaluate           2.6%        15            176       15.114       0.0027  146.2%              -         -            -           -
  converge           0.7%         5              5      150.000       0.0008  222.9%              -         -            -           -
  stamp_linear       0.7%         2            168        4.214       0.0007  198.4%              -         -            -           -
  plan               0.3%         2              2      165.000       0.0003 1055.8%              -         -            -           -
  unattributed      32.8%                                             0.0338
  weakest   not named: known gap, it needs the transient's trajectory for A6 (request 32; A6's backward sweep is built); plain noise at the operating point runs in its place; the regions above are what runs in its place | expected solve
  evidence  brief 2.5 (register item 3): A6 adjoint sampled noise; RESEARCH-challengers-v2 A6 and circuit-sim-by-hand complexity/01 section 1.4 (A05, transient adjoint): one forward run, then one backward sweep of transposed solves, O(T_s z_LU)
```

How to read them. `ac_sweep` binds on `factor`, as the research argues
(analyses/04 section 6: N_f complex factors on the DC pattern): 101 complex
factors of 1,113 unknowns are 58.7% of wall, at 52.8 times the machine
file's real pair rate. A complex pair is four real multiplies and two adds
on split planes, so the real rate is not this region's ceiling; no
calibration has measured a complex one. Before the frequencies replayed on
the operating point's pivot order (DECISIONS SS3) every lane took a fresh
pivoted factor: 73.5 ms of wall, factor at 228 times. The planner prices
neither case (`estimate ms` 0: its `iterations_estimate` counts Newton
iterations, and a sweep has one factor per lane and none), so `actual/est`
is empty. `dc_sweep` binds on `factor`, not on `evaluate` as argued: on 27
unknowns a factor is a few hundred pairs, near the probe's own clock reads
(the same small ring's `prelayout_sweep` binds on `factor` too, section 9),
and its unattributed 5.8% is over the 5% line for the same reason.
`noise_one_instant` is 11 stages: a factor and a transposed solve per
frequency at 13 unknowns, too small to name a region from, and measured
under load (32.8% unattributed).

The planner sees each of these queries as one lane: a sweep's points and
frequencies are lanes inside the query, not queries, so `features.lanes` is
1 and `dc_sweep`'s factor is priced as one operating point's eleven
factors (`actual/est` 1,194). Pricing them needs the analysis to report
its inner lane count to `features.of`; not built.

## 14. The production models through the library, and the release path

Same host, 2026-12-20, at the head of `modellib` (`main` merged): the
development build (`zig build bench -Dprobe`, the model library linked)
and the release build (`zig build bench -Drelease -Dprobe`, the models
compiled inline) run three times each, alternating, while another builder
held one core. Calls and items are the same on both paths and in every
run; times move by up to 40% between runs here. The three transient cases
of DECISIONS ML9, from the library's quietest run:

```
tran_prelayout_bsim4_single  (Pre-layout, single circuit; stages=500)
  runnable; queries 1, failed 0, Newton iterations at most 598; unknowns 504; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 851.042 ms, median of 5, spread 1.6% (846.572 to 859.960 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  evaluate          87.5%      1662         831000      896.344     744.8623    1.5%              -         -            -           -
  assemble           6.2%       829        3832808       13.873      53.1738    1.5%              -         -            -           -
  converge           2.4%       598            598    34516.375      20.6408    5.1%              -         -            -           -
  step_control       0.9%       693            693    11085.683       7.6824    1.5%              -         -            -           -
  factor             0.7%       598         597802       10.224       6.1121    4.5%          0.400    25.56x       0.1198       51.04
  symbolic           0.5%         1           2508     1611.121       4.0407   10.6%              -         -            -           -
  solve              0.4%       598            598     6211.381       3.7144    3.4%              -    12.34x       0.3010       12.34
  commit_snapshot    0.2%       231        7451136        0.236       1.7592    7.9%              -         -            -           -
  output             0.1%       234         945344        0.968       0.9147    9.4%              -         -            -           -
  stamp_linear       0.0%       232         126866        2.046       0.2596   27.7%              -         -            -           -
  schedule           0.0%         2              2    22507.000       0.0450   68.2%              -         -            -           -
  plan               0.0%         1              1     4472.000       0.0045   15.9%              -         -            -           -
  unattributed       0.9%                                             7.8327
  weakest   evaluate: 87.5% of wall, no ceiling to compare against: measure its rate | expected evaluate: matches

tran_prelayout_bsim4_sweep  (Pre-layout sweeps; stages=25 points=16)
  runnable; queries 16, failed 0, Newton iterations at most 600; unknowns 29; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 550.055 ms, median of 5, spread 2.1% (542.210 to 553.903 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  evaluate          93.8%      1778         711200      725.805     516.1928    2.2%              -         -            -           -
  assemble           2.2%       887        3573088        3.361      12.0104    1.3%              -         -            -           -
  converge           1.9%       656           9059     1159.783      10.5065    2.4%              -         -            -           -
  factor             0.5%       656         493359        5.448       2.6879   36.6%          0.400    13.62x       0.0902       29.79
  step_control       0.4%       693          11088      190.351       2.1106    2.2%              -         -            -           -
  solve              0.2%       656          10496      130.235       1.3669   25.1%              -     5.35x       0.2554        5.35
  output             0.2%       234         898304        1.057       0.9491    5.0%              -         -            -           -
  commit_snapshot    0.1%       231        6859776        0.102       0.6982    6.2%              -         -            -           -
  symbolic           0.0%         1            133     1476.361       0.1964   20.9%              -         -            -           -
  stamp_linear       0.0%       232         114656        1.711       0.1962    4.5%              -         -            -           -
  schedule           0.0%         2             32     1173.094       0.0375   90.2%              -         -            -           -
  plan               0.0%         1             16      292.500       0.0047   16.6%              -         -            -           -
  unattributed       0.6%                                             3.0983
  weakest   evaluate: 93.8% of wall, no ceiling to compare against: measure its rate | expected evaluate: matches

tran_postlayout_bsim4  (Post-layout, single run; stages=100 segments=10)
  runnable; queries 1, failed 0, Newton iterations at most 475; unknowns 1094; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 145.317 ms, median of 5, spread 1.0% (144.573 to 146.000 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  evaluate          67.4%      1416         141600      691.886      97.9711    0.3%              -         -            -           -
  assemble          11.9%       706        4094528        4.219      17.2737    9.0%              -         -            -           -
  factor             5.8%       475        1036252        8.078       8.3710    1.4%          0.400    20.20x       0.2612       32.04
  solve              4.1%       475            475    12524.676       5.9492    2.1%              -    10.86x       0.5480       10.86
  step_control       2.9%       693            693     6137.964       4.2536    3.3%              -         -            -           -
  converge           2.6%       475            475     8036.596       3.8174    7.4%              -         -            -           -
  commit_snapshot    2.3%       231       16173696        0.208       3.3641    2.1%              -         -            -           -
  output             0.7%       234        2049824        0.496       1.0175   16.4%              -         -            -           -
  symbolic           0.7%         1           3676      269.043       0.9890    9.9%              -         -            -           -
  stamp_linear       0.1%       232         184466        0.749       0.1382   27.1%              -         -            -           -
  schedule           0.0%         2              2    10506.000       0.0210  203.2%              -         -            -           -
  plan               0.0%         1              1     3067.000       0.0031   44.6%              -         -            -           -
  unattributed       1.5%                                             2.1481
  weakest   evaluate: 67.4% of wall, no ceiling to compare against: measure its rate | expected stamp_linear: differs
```

Every one runs the fixture's 2 ns of pulses in 231 accepted steps (each
lane of the sweep too), the same step count as the five-stage oracle deck
of ML8, so the step control is the deck's and the cost scales with the
stages. `evaluate` holds 87.5% of the 500-stage chain, inside the round-4
oracle's 83 to 88% for ngspice at 1k transistors; it holds 93.8% of the
sweep, whose lanes share one pattern, and 67.4% of the post-layout chain,
where the RC ladders add 990 linear unknowns and the factor and solve
grow (`expected stamp_linear: differs`: the extracted R and C are stamped
once per step, not per iteration, so restamping is 0.1% here).

`evaluate` per item (one instance at one point: `limit`, `linearize` and
the shift in one chunk call), best of three runs per path, and section
11's per-point figures of the design before:

| Case | Library | Inline | Inline against library | Section 11 (per point) |
|---|---|---|---|---|
| `prelayout_bsim4_small` | 909 ns | 884 ns | -2.8% | 1,144 ns |
| `prelayout_bsim4_large` | 1,077 ns | 1,028 ns | -4.6% | 1,308 ns |
| `prelayout_bsim4_sweep` | 1,183 ns | 1,153 ns | -2.5% | 1,613 ns |
| `postlayout_bsim4_dc` | 952 ns | 933 ns | -2.0% | 1,155 ns |
| `tran_prelayout_bsim4_single` | 896 ns | 919 ns | +2.4% | - |
| `tran_prelayout_bsim4_sweep` | 726 ns | 714 ns | -1.7% | - |
| `tran_postlayout_bsim4` | 687 ns | 679 ns | -1.1% | - |

Compiling the models inline gains nothing that this host can resolve: the
chunk loop and the model's body are one compilation unit on both paths,
and what the library path adds is one indirect call per chunk of up to
4,096 elements. The per-chunk calls are 18 to 27% below the per-point ones
of section 11, measured on the same host with one other builder; the
sweep gains most. The transient items count `accept` too (the stateful
BSIM4 commits at every accepted step, ML7): 831 evaluations per
transistor for 598 Newton iterations. ngspice's own rate on this host is
not measured (request 18).

## 15. Depth: nested dissection, supernodes, solve forms, the factor cache

Same host, 2026-12-20, `zig build bench -Dprobe` on `main` (6701411,
before) three times and on `depth` (after) twice, alternating, in this
worktree, while other builders held up to one core (load average about
2). Each figure is the best run's median, in ms. `calls,pairs` are the
factor region's calls and items. The AC sweep, whose report interleaves
with the TSV, is read from the text: factor 7.09 before and 6.55 after,
solve 2.66 and 2.39, wall 11.4 and 10.3.

```
case                            wall b    wall a     x |  factor b  factor a     x      calls,pairs b      calls,pairs a |  solve b  solve a     x |   symb b   symb a
cold_op_deep_chain               3.619     3.707  0.98 |     0.788     0.799  0.99              298,0              298,0 |    0.517    0.526  0.98 |    0.064    0.065
dc_sweep                         0.481     0.577  0.83 |     0.233     0.321  0.73            5,26542            5,26496 |    0.068    0.071  0.96 |    0.014    0.017
ensemble_op                     14.829    16.264  0.91 |     6.532     8.289  0.79           5,423982           5,423936 |    2.872    2.841  1.01 |    0.029    0.025
mixed_signal_counter             0.066     0.063  1.03 |     0.012     0.010  1.14            19,1520            19,1444 |    0.004    0.004  0.93 |    0.015    0.015
noise_one_instant                0.068     0.073  0.94 |     0.029     0.032  0.90             7,1343             7,1307 |    0.006    0.006  0.93 |    0.008    0.008
periodic_steady_state            0.022     0.022  0.98 |     0.004     0.004  1.09              5,180              5,162 |    0.001    0.001  0.89 |    0.007    0.007
postlayout_bsim4_dc            248.431   265.748  0.93 |    13.291    13.801  0.96        146,1613766        146,1602788 |    9.348    9.611  0.97 |    5.513    5.665
postlayout_thick_dc           1361.553   657.711  2.07 |  1145.408   415.384  2.76       6,1030087114        6,882931812 |   34.860   32.328  1.08 |  144.007  165.724
postlayout_thin_dc              63.191    54.173  1.17 |    26.545    15.945  1.66          5,1666844          5,1486838 |    5.528    5.730  0.96 |   19.479   20.078
prelayout_bsim4_large         2113.540  2030.631  1.04 |    17.493    18.994  0.92        170,1709658        170,1699660 |   10.199   10.624  0.96 |   43.833   49.784
prelayout_bsim4_small            6.998     7.110  0.98 |     0.089     0.090  0.99            61,6014            61,5917 |    0.042    0.045  0.92 |    0.268    0.287
prelayout_bsim4_sweep          537.173   552.108  0.97 |     2.315     2.479  0.93          61,378785          61,378688 |    0.768    0.770  1.00 |    0.375    0.356
prelayout_single_large          10.625    10.498  1.01 |     2.587     2.421  1.07           5,200000           5,180000 |    0.744    0.775  0.96 |    4.274    4.344
prelayout_single_small           0.040     0.039  1.01 |     0.009     0.008  1.07              5,460              5,414 |    0.002    0.002  0.90 |    0.013    0.015
prelayout_sweep                  0.511     0.596  0.86 |     0.246     0.326  0.75            5,26542            5,26496 |    0.071    0.072  0.98 |    0.016    0.015
tran_postlayout_bsim4          154.815   154.442  1.00 |     8.058     8.163  0.99        475,1036252        475,1034075 |    5.896    5.912  1.00 |    1.048    1.055
tran_postlayout_thin          1495.552  1128.758  1.32 |   589.238   294.307  2.00       214,38701290       214,38521284 |  141.352  145.812  0.97 |   21.270   20.964
tran_prelayout_bsim4_single    788.540   818.093  0.96 |     5.894     6.100  0.97         598,597802         598,596804 |    3.580    3.813  0.94 |    3.870    3.937
tran_prelayout_bsim4_sweep     601.296   594.953  1.01 |     1.695     1.673  1.01         656,493359         656,493312 |    0.981    1.007  0.97 |    0.182    0.195
tran_prelayout_single          116.537   119.870  0.97 |    21.998    23.910  0.92       4127,2740992       4127,2740328 |   10.801   11.044  0.98 |    0.173    0.184
tran_prelayout_sweep           296.962   295.154  1.01 |    38.895    43.421  0.90      5805,17089966      5805,17089920 |   22.642   24.671  0.92 |    0.033    0.034
two_time_scales                 41.162    41.517  0.99 |     8.526     8.772  0.97       4117,1651318       4117,1650917 |    3.697    3.668  1.01 |    0.071    0.075
```

Where `factor` binds the depth work pays: the thick DC case 2.76x in
`factor` and 2.07x in wall (its batch's first factor now replays on trial
on the symbolic step's own order, K13, instead of pivoting 147M pairs
afresh, and the replay runs by supernode runs, K12), the thin DC case 1.66x
and the thin transient 2.00x in `factor` (the column walk in step order,
not level order, K12; nested dissection is built there only when the
session refactors many times on a thick block). Where it does not: DC
sweeps and the ensemble, whose 64 or 1,024 lanes all fall back to fresh
factors after the first iterate (as on `main`), pay the sorted columns of
each fresh factor (0.73 to 0.79x of `factor`, under 2 ms; K21). The rest
moves within the host's noise.

The thin transient after:

```
tran_postlayout_thin  (Post-layout, single run; stages=6667 segments=10)
  runnable; queries 1, failed 0, Newton iterations at most 214; unknowns 73339; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 1296.712 ms, median of 5, spread 13.5% (1194.866 to 1370.241 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          29.4%       321      111287490        3.425     381.1780   13.9%              -         -            -           -
  factor            24.4%       214       38521284        8.206     316.1220   13.3%          0.400    20.52x      21.6007       14.63
  solve             11.9%       214            214   722831.977     154.6860    8.7%              -     3.87x      40.0020        3.87
  step_control      10.5%       321            321   425392.495     136.5510   18.9%              -         -            -           -
  commit_snapshot   10.4%       107      502225472        0.268     134.6413    9.8%              -         -            -           -
  evaluate           3.2%       431        2873477       14.397      41.3685   84.1%              -         -            -           -
  converge           3.1%       214            214   190209.921      40.7049   16.8%              -         -            -           -
  output             2.9%       110       64539184        0.582      37.5736   57.4%              -         -            -           -
  symbolic           2.1%         1         226681      121.369      27.5120   22.6%              -         -            -           -
  stamp_linear       0.3%       108        2260251        1.736       3.9247   32.7%              -         -            -           -
  schedule           0.0%         2              2   128579.500       0.2572   35.4%              -         -            -           -
  plan               0.0%         1              1     5898.000       0.0059   33.4%              -         -            -           -
  unattributed       1.7%                                            22.1864
  weakest   assemble: 29.4% of wall, no ceiling to compare against: measure its rate | expected stamp_linear: differs
```

### 15.1 The orderings on the bench's structures

Counts of the symbolic step (one thread; `tests/orderings.zig` checks the
same counts against a dense elimination on smaller copies):

| Structure | Order | n | F (pairs) | nnz(L+U) | depth | supernodes, widest |
|---|---|---|---|---|---|---|
| thick SRAM 64 by 192 | minimum degree | 73,731 | 147,155,302 | 3,211,680 | 1,691 | 66,833, 89 |
| thick SRAM 64 by 192 | nested dissection | 73,731 | 186,221,670 | 3,713,196 | 615 | 64,279, 105 |
| SRAM 32 by 48 | minimum degree | 9,219 | 4,751,639 | 263,751 | 395 | 8,363, 27 |
| SRAM 32 by 48 | nested dissection | 9,219 | 7,507,673 | 322,910 | 214 | 8,004, 55 |
| thin ring 6,667 by 10 | minimum degree | 73,339 | 180,006 | 333,350 | 36,671 | 73,337 |
| thin ring 6,667 by 10 | nested dissection | 73,339 | 158,419 | 307,834 | 133 | 66,893 |

Nested dissection trades fill for depth on the thick array (1.27x the
pairs, 0.36x the depth) and wins both on the thin ring. Its symbolic step
costs about 520 ms on the thick array against 170 ms for minimum degree,
which is why the spine builds it only where many refactors repay it (K14).

### 15.2 The solve forms on this CPU

One thread, one factor shared by R right-hand sides at full lane width
(`solve_forms.zig`'s bodies; a scratch timing, best of 3 to 20). Levels
are the inverted-block schedule's per sweep; factors are the partitioned
inverse's for L and U; "inversion" is each form's preparation after a
factor, one lane.

| Structure | blocks (widest) | levels fw / bw | block entries over L+U | factors L / U | inversion: blocks, products (ms) | refactor (ms) |
|---|---|---|---|---|---|---|
| thick, minimum degree | 51,319 (64) | 301 / 302 | 1.07x | 12,868 / 9,909 | 3.53, 17.88 | 64.7 |
| thick, nested dissection | 29,533 (64) | 203 / 207 | 1.09x | 32,520 / 26,069 | 5.05, 20.04 | 87.6 |
| SRAM 32 by 48, minimum degree | 6,343 (28) | 120 / 120 | 1.08x | 1,725 / 1,279 | 0.24, 0.71 | 2.52 |
| thin ring, minimum degree | 23,336 (5) | 23,334 / 23,336 | 1.94x | 36,669 / 36,670 | 1.44, 0.94 | 1.10 |
| thin ring, nested dissection | 20,379 (6) | 35 / 43 | 1.88x | 59,448 / 70,463 | 1.42, 1.06 | 1.18 |

Solve time against replay (replay's time over the form's, without the inversion):

| Structure | R = 1 | 4 | 16 | 64 |
|---|---|---|---|---|
| thick, minimum degree: blocks, products | 0.46, 0.63 | 0.60, 0.71 | 0.66, 0.84 | 0.89, 1.02 |
| thick, nested dissection: blocks, products | 0.35, 0.54 | 0.44, 0.64 | 0.59, 0.84 | 0.63, 0.99 |
| SRAM 32 by 48, nested dissection: blocks, products | 0.57, 0.81 | 0.64, 0.84 | 0.86, 0.93 | 1.03, 1.01 |
| thin ring, minimum degree: blocks, products | 0.82, 1.01 | 1.03, 1.18 | 1.23, 1.17 | 1.09, 1.09 |
| thin ring, nested dissection: blocks, products | 0.47, 1.11 | 0.51, 1.12 | 0.80, 1.24 | 0.77, 1.23 |

With the inversion paid once per factor, only inverse products on the thin
ring under nested dissection beat replay, from 64 right-hand sides (14.05
ms against 11.47 + 1.06, 1.12x; at 16, 0.92x): the one host row of
`src/bench/machine.zon`. Their gain is the reciprocal multiply in place of
the backward sweep's division, not their depth (K17). Replay with one
shared factor ran 47 ms for 64 right-hand sides on the thick array (0.73 ms
each against 3.75 ms alone); the same factor copied into 64 lanes ran 485
ms: sharing pays 10x there, 15x under nested dissection, 7 to 13x on the
SRAM of 32 by 48 and the thin ring.

### 15.3 The column walk, the runs and the order of the walk

Refactor of one lane, one thread, ns per pair: the thick array 0.662 by
columns and 0.434 by runs (1.52x; 1.08x at four lanes); the SRAM of 32 by
48 at four lanes 0.259 and 0.254; 16 by 24 at four lanes 0.313 and 0.349;
the 333-stage ring 5.14 and 5.96. The column walk in step order against
level order on the thin ring of 73k unknowns: 0.7 ms against 2.3 ms.

## 16. N2's kill test: a gain in time against the direct solve

Same host, 2026-12-20, `zig build bench -Dprobe -- <case> workers=1` with
`ordering=nested_dissection` for the direct solve under nested dissection
and `linear=torn_krylov preconditioner=single` for N2, one case per run
(request 37), medians of 5, ms. Direct is sparse LU with replay under
minimum degree (MD) or nested dissection (ND); N2 falls back on MD's
factor. "Pairs" are multiply-adds: the factor region's items, and for N2's
solves its own count (`Report.krylov`: operator, both preconditioner
solves, the bridge, orthogonalisation, the recomputed residual, and the
fallbacks' factors and solves). The BSIM4 grid (`postlayout_bsim4_mesh_dc`,
new) is 24 rows of 24 BSIM4 inverters on two RC supply meshes with
coupling capacitors between neighbouring rows' wires: 3,940 unknowns, F/n
about 7,000 under MD, the thick structure N2 is registered for.

| Case | unknowns | Newton | wall MD | wall ND | wall N2 | N2 vs MD, ND | factor + solve MD / ND / N2 | pairs: MD factor / N2 factor + solve | Krylov steps per solve | solved directly |
|---|---|---|---|---|---|---|---|---|---|---|
| `postlayout_thick_dc` (SRAM 64 by 192, square-law) | 73,731 | 6 | 790 | 1,348 | 364 | 2.17x, 3.70x | 543 / 608 / 106 | 883M / 13.5M + 54.2M | 4.7 | 0 of 6 |
| `postlayout_bsim4_mesh_dc` (BSIM4 grid) | 3,940 | 60 / 43 / 61 | 941 | 1,368 | 329 to 379 | 2.5 to 2.9x, 3.6 to 4.2x | 821 / 1,243 / 232 | 1,671M / 10.6M + 104.7M | 3.8 | 4 of 61 (1 refused) |
| `postlayout_thin_dc` (ring, RC wires) | 73,339 | 5 | 63 | 220 | 86 | 0.73x, 2.6x | 25 / 29 / 35 | 1.49M / 1.49M + 5.8M | 1.0 | 0 |
| `postlayout_bsim4_dc` (BSIM4 chain, RC wires) | 5,494 | 146 / 93 / 144 | 209 | 151 | 262 | 0.80x, 0.58x | 23 / 24 / 52 | 1.60M / 1.61M + 12.6M | 0.9 | 19 of 144 (3 refused) |
| `tran_postlayout_bsim4` | 1,094 | 475 | 149 | 156 | 163 | 0.92x, 0.96x | 15 / 19 / 27 | 1.03M / 1.03M + 7.8M | 0.9 per Newton iteration | 0 |
| `tran_postlayout_thin` | 73,339 | 214 | 1,215 | 1,477 | 1,791 | 0.68x, 0.82x | 458 / 511 / 908 | 38.5M / 38.5M + 246.8M | 1.0 per Newton iteration, 2.0 per step | 0 |

What it says:
- **Where there is a supply mesh, N2 wins by time**: 2.2x and 2.5 to 2.9x in
  wall against the faster direct ordering (minimum degree here; nested
  dissection is slower on both, its counts no lower on this bisection,
  K14), 3.7x and 3.6 to 4.2x against nested dissection, 4 to 5x in factor
  plus solve. By counts it is 13x and 14.5x fewer multiply-adds, so time
  gives back a third to a half of the counted gain: the Krylov steps are
  memory-bound vector passes and the fallbacks are full direct factors.
  Krylov steps stay small, 3.8 to 4.7 per Newton iteration, against
  round 4's 17 to 42 on 73k to 795k unknowns with synthetic devices.
- **With BSIM4 devices** (the grid): the same Newton path within one
  iteration (61 against 60 under MD), 4 of 61 solves taken directly (the
  first iterates, where the device values swing; one with its cell factor
  singular), and evaluation becomes the second region (21%) once the
  factor is gone. On the BSIM4 chain (no mesh) N2 is the direct factor
  plus overhead, its Krylov bound is 1, and it falls back on 19 of 144
  solves: 0.58 to 0.80x.
- **Without a mesh N2 has nothing to tear** and loses 0.6 to 0.9x: the cell
  block is the whole matrix. Those factors have F/nnz(L+U) of 2.5 to 4, so
  the 2g + 4 rule never admits N2 there; the planner would not choose it.
- **Not measured**: the BSIM4 grid in time does not complete on the direct
  path either (request 38), so N2's gain in a post-layout transient with
  mesh refreshes per step size is still a count (round 4), not a time.

Verdict: N2 stays registered as the tolerance-class candidate for
post-layout blocks with supply meshes: it passes its restated kill test
(a gain in time, not 30 iterations) on both mesh structures here, on DC,
with square-law and with BSIM4 devices. It is proven (DECISIONS TK6) but
chosen only by a pin until g is known before planning (TK8).

## 17. The periodic and mixed-signal cases

Same host, 2026-12-20, `zig build bench -Dprobe -- <case>` on the branch
`steady`, one case per run (request 37), workers 2, medians of 5. Three
cases that were known gaps or new run: `periodic_steady_state` (shooting,
the planner's choice), `harmonic_balance` (new; harmonic balance, pinned
by the case, DECISIONS P12) and `mixed_signal_counter` (the transient over
the digital primitives, DECISIONS P9). The BSIM4 oscillator case was not
added (P12).

```
periodic_steady_state  (Periodic and RF; stages=11)
  runnable; queries 1, failed 0, Newton iterations at most 3; unknowns 13; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 14.070 ms, median of 5, spread 28.4% (13.810 to 17.812 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          23.9%     10766         718886        4.677       3.3626    2.1%              -         -            -           -
  solve             18.7%     10740          16540      159.316       2.6351    1.2%              -    90.35x       0.0292       90.35
  factor            16.0%      8140         146520       15.363       2.2510   14.7%          0.434    35.40x       0.0094      240.13
  evaluate          12.5%     16308         179388        9.784       1.7551  231.0%              -         -            -           -
  converge           8.7%      8143           8143      149.609       1.2183  111.9%              -         -            -           -
  step_control       3.9%      5200           5200      104.972       0.5459    5.5%              -         -            -           -
  stamp_linear       0.6%      2628           3392       26.714       0.0906   15.6%              -         -            -           -
  commit_snapshot    0.5%      2600         270400        0.274       0.0740   27.9%              -         -            -           -
  symbolic           0.1%         1             47      264.340       0.0124  106.9%              -         -            -           -
  output             0.1%         2          22616        0.547       0.0124   97.3%              -         -            -           -
  schedule           0.0%         2              2      941.500       0.0019  204.9%              -         -            -           -
  plan               0.0%         1              1      619.000       0.0006  435.7%              -         -            -           -
  unattributed      15.0%                                             2.1100
  weakest   assemble: 23.9% of wall, no ceiling to compare against: measure its rate | expected solve: differs
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)

harmonic_balance  (Periodic and RF; sections=24 harmonics=16)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 26; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 6.699 ms, median of 5, spread 61.3% (3.359 to 7.463 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  solve             94.2%        20             60   105126.483       6.3076   65.8%              -   161.48x       0.0391      161.48
  evaluate           1.7%        20           5088       22.460       0.1143   30.7%              -         -            -           -
  assemble           1.4%        26          26560        3.475       0.0923    5.8%              -         -            -           -
  factor             0.7%        20           2668       16.545       0.0441   61.3%          0.434    38.12x       0.0120        3.69
  symbolic           0.3%         1             75      273.600       0.0205   40.0%              -         -            -           -
  output             0.2%         3           7760        1.581       0.0123   52.1%              -         -            -           -
  converge           0.1%        20            212       37.325       0.0079   10.9%              -         -            -           -
  schedule           0.1%         3             36      203.556       0.0073   57.4%              -         -            -           -
  stamp_linear       0.0%         2           5134        0.577       0.0030  142.3%              -         -            -           -
  plan               0.0%         2              2      639.500       0.0013  204.1%              -         -            -           -
  unattributed       1.3%                                             0.0886
  weakest   solve: 94.2% of wall, 161.48x the plan's estimate: far from its ceiling, fix the code | expected solve: matches

mixed_signal_counter  (Mixed-signal; flip_flops=8 periods=32)
  runnable; queries 1, failed 0, Newton iterations at most 8478; unknowns 18; linear sparse_lu (the features do not admit the alternative), width w4, workers 2
  wall 19.183 ms, median of 5, spread 14.9% (17.538 to 20.399 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  assemble          22.2%     12884         890396        4.792       4.2665   69.8%              -         -            -           -
  factor            19.7%      8480          67840       55.835       3.7879   66.3%          0.434   128.65x       0.0010     3636.58
  step_control      10.1%     12717          12717      152.122       1.9345    2.7%              -         -            -           -
  commit_snapshot   10.0%      4239        4795632        0.402       1.9273   78.4%              -         -            -           -
  solve              5.5%      8480           8480      124.506       1.0558   83.1%              -   238.50x       0.0044      238.50
  converge           4.0%      8480           8480       91.381       0.7749  149.5%              -         -            -           -
  evaluate           3.1%     12799         102392        5.765       0.5902    5.0%              -         -            -           -
  output             1.5%      4243         631688        0.465       0.2940   15.1%              -         -            -           -
  events             1.4%      4239            165     1616.552       0.2667    0.5%              -         -            -           -
  stamp_linear       1.4%      4241          48815        5.330       0.2602    5.4%              -         -            -           -
  symbolic           0.1%         1             34      671.441       0.0228   26.7%              -         -            -           -
  schedule           0.1%         3              4     4652.000       0.0186  181.7%              -         -            -           -
  plan               0.0%         2              2     2446.500       0.0049   48.6%              -         -            -           -
  unattributed      20.7%                                             3.9790
  weakest   assemble: 22.2% of wall, no ceiling to compare against: measure its rate | expected events: differs
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)
```

What it says:
- **Shooting on the ring** converges in 3 updates after 10 settling
  periods (the brief's evidence: 4 shooting-Newton iterations): 13
  periods of 200 steps, about 3.1 Newton iterations a step, the three
  shooting periods carrying 14 sensitivity columns (13 unknowns and the
  period; `solve`'s 8,400 column items). The work is the flow's, spread over
  assembly, the column solves (`solve` holds both Newton's and the
  sensitivities' solves) and the factor; the expected `solve` is second, at
  18.7%. 15% is unattributed: 64,000 region calls of about 200 ns each on
  13 unknowns, so the probe's own clock reads between regions (about 30 ns
  a call, section 4.3) are most of it, as on the 25-stage ring of section
  12. A larger ring would bring it under 5% and make the dense update's
  `N^2` columns the cost.
- **Harmonic balance on the ladder** is the GMRES solve, as A07 section 7
  predicts: 94% of wall in 20 Newton-step solves of 33 samples by 26
  unknowns (858 real unknowns), about 0.3 ms each; the preconditioner's
  factor (17 complex lanes of the mean `G + jkwC`) is 0.7%. The run
  measured 3.3 to 7.5 ms across runs on this host (another builder's
  build ran alongside); its counts did not move.
- **The ripple counter** runs 4,239 accepted steps and 165 located clock
  crossings in 32 clock periods: events are 1.4% of wall, not the binding
  region the brief's evidence expects. What a crossing costs is in the
  steps it cuts (the restart at order 1 and the short step after it), so it
  shows in `assemble`, `factor` and `step_control`. 20.7% is unattributed:
  the transient's truncation-error and step-machine work outside every
  region (request 42), and the clock reads on an 18-unknown circuit.


## 18. The bottleneck research's remaining fixes: items 3, 4, 5 and 11

Same host, 2026-12-20, branch `perf`. Method as the research's
(`research/bottlenecks/scripts/ab_cases.sh`): `zig build bench -Dprobe`
binaries of the two commits run back to back, alternating, `workers=2`;
each figure is the median over the rounds of the bench's own median of 5
(ms), with its spread over the rounds ((max - min) / median). Load is the
one-minute average before each run; above 1 another builder's compile
(nice 10) held the second vCPU part of the time, and the evaluate-bound
BSIM4 cases at 2 workers swing by up to 60% with it (below). Calls and
items are identical between rounds, so they are not repeated where they
do not move. Raw TSVs are not kept.

### 18.1 Item 3: lane batches keep SIMD after a re-pivot (DECISIONS K22, K23)

`main` at 17955d4 against K22 (ba1f821) and K23 (150ad9e), five rounds,
load 3.1 to 3.3.

| Case | wall main / K22 / K23 | x (K23) | factor main / K22 / K23 | x | solve main / K23 | x | pairs main / K23 |
|---|---|---|---|---|---|---|---|
| `prelayout_sweep` | 0.833 / 0.674 / 0.439 | 1.90 | 0.365 / 0.283 / 0.094 | 3.88 | 0.076 / 0.022 | 3.45 | 26,496 / 17,710 |
| `dc_sweep` | 0.803 / 0.640 / 0.438 | 1.83 | 0.356 / 0.287 / 0.097 | 3.68 | 0.075 / 0.022 | 3.49 | 26,496 / 17,710 |
| `ensemble_op` | 16.35 / 12.39 / 7.83 | 2.09 | 7.31 / 6.15 / 1.88 | 3.89 | 2.88 / 0.79 | 3.63 | 423,936 / 282,670 |

K22 re-keys the planes when every lane on them falls back and skips their
replay and solve for groups that hold none of their lanes; it left one
fresh pivoted factor per lane at the second iterate, 74% of the factor's
instructions (callgrind, 384 fresh factors of about 45,000 instructions
each). K23 replaces all but the first with a trial replay on the re-keyed
structure. The pairs fall because the planes' are counted for their own
lanes only (`main` counted every lane twice once all fell back). Spreads
0.06 to 0.28.

### 18.2 Item 4: assembly by existence (DECISIONS A1)

K23 (150ad9e) against A1 (e4fbc26), three rounds, load 2.5 to 2.9.

| Case | assemble before / after | x | wall before / after | x |
|---|---|---|---|---|
| `tran_postlayout_thin` | 430.3 / 206.9 | 2.08 | 1,382 / 1,109 | 1.25 |
| `tran_postlayout_bsim4` | 19.72 / 13.19 | 1.50 | 154.3 / 147.4 | 1.05 |
| `postlayout_thin_dc` | 6.35 / 4.30 | 1.48 | 56.4 / 58.0 | 0.97 |
| `tran_prelayout_sweep` | 66.66 / 48.32 | 1.38 | 335.8 / 312.8 | 1.07 |
| `prelayout_single_large` | 0.847 / 0.794 | 1.07 | 9.91 / 10.07 | 0.98 |
| `two_time_scales` | 9.62 / 8.97 | 1.07 | 38.5 / 37.8 | 1.02 |
| `tran_prelayout_single` | 29.19 / 28.09 | 1.04 | 110.3 / 106.1 | 1.04 |

The research argued assemble -50 to -70% and wall -14 to -19% on the thin
transient: measured -52% and -20%. The rings gain little: on 335 to
10,003 unknowns a Newton iteration's assembly is a few microseconds and
the product, the pool run and the region itself are most of it.

### 18.3 Item 5: the pool's wake (DECISIONS A2: measured, reverted)

The microbenchmark (`research/bottlenecks/pool/pool_bench_spin.zig`,
`logs/pool_bench_spin.tsv`, load 0.8), one run on 2 workers, us, median of 501:

| chunks x work, caller's gap between runs | no spin | spin of 22 us |
|---|---|---|
| 2 x 0, gap 0 to 15 us | 22.6 to 24.2 | 0.93 |
| 2 x 0, gap 150 us | 24.7 | 12.4 |
| 16 x 1.5 us, gap 0 to 15 us | 34.6 to 35.0 (one worker: 23.5) | 12.9 |

On the bench, 2 workers against one (A1's binary, five rounds, load 1.0 to
1.3): `tran_prelayout_sweep` 0.90x (the research's 0.54x is gone with
items 3 and 4), `prelayout_single_large` 0.84x, `ensemble_op` 1.25x,
`tran_prelayout_bsim4_sweep` 1.34x. The spin then gave 1.03 to 1.11x on
those, but on the merged branch, interleaved three ways (`main`, this
branch without and with the spin, three rounds, load 0.9 to 2.2), it gave
0.84 to 0.97x on five of seven cases and `evaluate` 0.43 to 0.77x; a 2 us
spin gave 0.99 to 1.19x inside the spreads; chunks of 16,384 elements in
place of 4,096 gave 0.99 to 1.05x. None is kept.

### 18.4 Item 11: one pattern build per topology (DECISIONS A3)

The merged branch (80da831) against A3 (05449f6), four rounds, load 1.0 to
1.4. Symbolic is once per session.

| Case | slots | symbolic before / after | x | wall x |
|---|---|---|---|---|
| `prelayout_single_large` | 40,007 | 4.985 / 4.341 | 1.15 | 1.08 |
| `prelayout_bsim4_large` | 25,008 | 56.06 / 48.23 | 1.16 | 1.04 |
| `postlayout_bsim4_dc` | 18,476 | 6.000 / 5.373 | 1.12 | 0.95 (spread 0.36) |
| `postlayout_thin_dc` | 226,681 | 28.77 / 26.52 | 1.08 | 1.05 |
| `tran_postlayout_thin` | 226,681 | 30.14 / 28.02 | 1.08 | 1.02 |
| `postlayout_thick_dc` | 392,709 | 192.4 / 190.9 | 1.01 | 0.99 |

Callgrind on the 10k ring (seven sessions, x86_64_v2 build): the
technique's part of the symbolic step was 262.8M of its 395M instructions;
after the single-pass pulls, the counting without instances and the keys
read once it was 232.7M of 365M (the subset of `G`'s pattern came after
and was measured on the bench only). The sparse LU's own symbolic step
(130M, half of it minimum degree) is the rest and is not item 11's.

### 18.5 Before and after: `main` (3943b15) against this branch (1f023be)

Three rounds, load 1.2 to 2.3, all 25 cases. Wall in ms; regions where an
item moved them.

| Case | wall main | wall perf | x | what moved (main / perf, ms) |
|---|---|---|---|---|
| `dc_sweep` | 0.815 | 0.242 | 3.36 | factor 0.354 / 0.069, solve 0.075 / 0.021 |
| `prelayout_sweep` | 0.814 | 0.248 | 3.28 | factor 0.353 / 0.070, solve 0.074 / 0.021 |
| `ensemble_op` | 15.84 | 8.25 | 1.92 | factor 7.18 / 2.71, solve 2.81 / 0.94 |
| `postlayout_bsim4_mesh_dc` | 915.0 | 653.0 | 1.40 | factor 780.6 / 528.7 (pairs 1.67e9 / 0.85e9), solve 37.9 / 16.0 |
| `prelayout_single_large` | 11.97 | 9.67 | 1.24 | solve 0.820 / 0.449, assemble 1.227 / 0.871, symbolic 4.74 / 4.42 |
| `tran_postlayout_thin` | 1,288 | 1,092 | 1.18 | assemble 372.8 / 198.2 |
| `prelayout_single_small` | 0.040 | 0.034 | 1.17 | |
| `mixed_signal_counter` | 15.60 | 13.84 | 1.13 | |
| `noise_one_instant` | 0.081 | 0.072 | 1.13 | |
| `postlayout_thin_dc` | 59.09 | 53.27 | 1.11 | factor 17.10 / 13.88, solve 6.32 / 3.36, assemble 5.85 / 3.49 |
| `periodic_steady_state` | 13.81 | 12.67 | 1.09 | |
| `ac_sweep` | 10.43 | 9.98 | 1.05 | assemble 0.567 / 0.453 |
| `tran_postlayout_bsim4` | 157.0 | 151.3 | 1.04 | assemble 23.6 / 13.7 |
| `cold_op_deep_chain` | 3.300 | 3.210 | 1.03 | |
| `tran_prelayout_single` | 107.9 | 105.1 | 1.03 | |
| the other eight | | | 1.00 to 1.02 | |
| `prelayout_bsim4_large` | 1,275 | 2,170 | 0.59 (spreads 0.56, 0.44) | evaluate at 2 workers; four more rounds: 2,202 / 1,720, 1.28x (spreads 0.51, 0.58) |
| `prelayout_bsim4_sweep` | 314.0 | 436.2 | 0.72 (spreads 0.43, 0.42) | the same; four more rounds 1.22x (spreads 0.45, 0.49) |

The single-lane post-layout cases gain from item 3 as well: once their
one lane falls back, the planes it left no longer replay and solve beside
its own factor. No item touches the BSIM4 evaluation; its 2-worker time
follows the second vCPU's other tenant, in either direction.

## 19. Bit-equal bypass (registered item 6): the pre-layout cases with and without it

Same host, 2026-12-20, branch `remaining`. `zig build bench -Dprobe --
<case> workers=1 bypass=none|bit_equal`, the bench's median of 5 (ms),
load under 1 except where said. Evaluations are the `evaluate` region's
items: elements (an instance in one lane) evaluated, so with bypass the
ranges' covered elements (DECISIONS RM2). The P1 and P2 shares were
counted with a temporary counter in `assembly/bypass.zig` over the same
runs (not kept): P1 is the share of elements whose inputs had not moved,
P2 the share of the rest that read another element's evaluation. Results
are bitwise those without bypass (`tests/bypass/`).

| Case | evaluations none / bypass | P1 skips | P2 shares | evaluate none / bypass | wall none / bypass |
|---|---|---|---|---|---|
| `tran_prelayout_bsim4_single` (500 stages, BSIM4) | 831,000 / 684,848 | 0.17% | 24.6% | 664.1 / 578.9 | 773.9 / 679.3 |
| `prelayout_bsim4_small` (50 stages, operating point) | 6,100 / 5,334 | 3.7% | 9.2% | 5.90 / 5.74 | 7.04 / 6.78 |
| `prelayout_bsim4_large` (5,000 stages, operating point) | 1,700,000 / 1,062,678 | 0.06% | 42.0% | 2,017 to 2,131 / 1,589 to 1,614 | 2,467 to 2,617 / 1,956 to 1,998 |
| `prelayout_bsim4_sweep` (50 stages, 64 lanes) | 390,400 / 354,744 | 4.7% | 9.0% | 406.1 / 454.3 | 461.1 / 513.7 |
| `tran_prelayout_bsim4_sweep` (16 lanes) | 711,200 / 709,664 | 0.15% | 0.14% | 545.3 / 597.5 | 615.6 / 667.8 |
| `tran_prelayout_single` (square law) | 2,749,581 / 529,979 | 79.6% | 6.4% | 10.0 / 22.0 | 105.0 / 117.3 |
| `prelayout_single_large` (square law, 10,000 stages) | 110,011 / 88 | 0% | 99.9% | 0.57 / 1.57 | 9.97 / 10.04 |
| `prelayout_sweep` (square law, 64 lanes) | 17,600 / 9,706 | 0.1% | 77% | 0.056 / 0.279 | 0.251 / 0.531 |

The large operating point's runs without bypass vary from run to run (the
first at 2,177 ms with a 53% spread; three later ones 2,467 to 2,617 ms at
1,187 to 1,254 ns an evaluation); the range is given.

The cost of bypass, its selection and its copies, per element it looks
at, against one evaluation without it: 38 ns (4.8%) on the 1,000-instance
batches of the transient, 75 ns (9.8%) on the transient sweep, about
205 ns (17%) on the 5,000-instance operating point and 219 ns (21%) on the
64-lane sweep: the key columns of a large batch leave the cache, and each
member copies 142 outputs. Gathering the evaluated elements into compact
planes and scattering their outputs back, the first form built, cost 9.8%
on the transient and 25 to 31% on the large operating point (DECISIONS
RM2). On the square-law model an evaluation is about 4 ns, under the
selection's own cost, so bypass slows every such case though it removes
up to 99.9% of its evaluations.

Kill lines (round 3 `prelayout/REPORT.md`; docs/RESEARCH.md item 6): P1 at
exact bits skips 0.06 to 4.7% of BSIM4 evaluations, under its 30% line;
P2 shares 24.6% on the transient chain and 42% on the deep operating
point (over 30% there only), and its selection costs more than 10% of an
evaluation exactly where it passes the duplicate line. Wall time: 12%
less on the BSIM4 transient chain, 19 to 24% less on the deep operating
point, 11 and 8% more on the two BSIM4 sweeps.

## 20. P4, the wave-order start (registered item 7): the operating-point cases with and without it

Same host, 2026-12-20, branch `remaining`. `zig build bench -Dprobe --
<case> workers=1 initialiser=continuation|wave_order`, the bench's median
of 5 (ms). Evaluations are the `evaluate` region's items (instances times
lanes); with P4 they hold its two probes, its waves' instances and
ordinary Newton's passes after it. Every lane converges by the unchanged
acceptance test either way.

| Case | evaluations ladder / P4 | Newton iterations ladder / P4 | wall ladder / P4 |
|---|---|---|---|
| `prelayout_bsim4_small` (50 stages, input 0 V) | 6,100 / 900 | 61 / 2 | 6.94 / 1.74 to 2.52 |
| `prelayout_bsim4_large` (5,000 stages) | 1,700,000 / 90,000 | 170 / 2 | 2,121 / 218 |
| `prelayout_bsim4_sweep` (50 stages, 64 lanes) | 390,400 / 64,000 | 61 / 2 | 615 / 68 |
| `postlayout_bsim4_dc` | 146,000 / 9,000 | 146 / 2 | 182 / 22.3 |
| `cold_op_deep_chain` (square law, 200 stages, mid-rail input) | 119,400 / 3,000 | 298 / 2 | 3.24 / 0.35 |
| `prelayout_single_large` (square law, 10,000 stages, input 0 V) | 110,011 / 150,015 | 5 / 5 | 9.33 / 10.66 |
| `prelayout_single_small` (square law, 25 stages) | 275 / 375 | 5 / 2 | 0.036 / 0.061 |
| `prelayout_sweep` (square law, 64 lanes) | 17,600 / 24,000 | 5 / 2 | 0.257 / 1.6 to 3.0 |
| `dc_sweep` | 17,600 / 24,000 | 319 / 128 (all lanes) | 0.380 / 2.96 |
| `ensemble_op` (1,024 lanes) | 281,600 / 384,000 | 5 / 2 | 9.94 / 32.7 |
| `postlayout_thin_dc` (73,339 unknowns) | 73,337 / 100,005 | 5 / 5 | 44.1 / 50.2 |

BSIM4: 6.1 to 18.9 times fewer evaluations (9 to 10 an instance where
the ladder took 61 to 170) and 2.7 to 9.7 times less wall time, the deep chain
most. The round-4 ngspice baseline on BSIM4 chains (31 to 552 iterations at
50 to 10,000 stages) is the same order as this core's ladder. The square
law: 40 times fewer evaluations where the ladder struggles (the deep chain,
298 iterations), but where plain Newton takes 5 iterations P4's two probes
and its own host work cost more than they save: its per-unknown, per-lane
residuals and dense solves are 73% of the 64-lane sweep's wall, and an
evaluation there costs about 5 ns. Hence the admission (DECISIONS RM6):
the planner chooses P4 for an operating point whose instances stage at
least 64 outputs on average, which takes it on every BSIM4 case above and
on none of the square-law ones. The largest component of the chains,
rails torn, is one unknown (`tests/wave_order.zig`).

## 21. B4's shared factor (registered item 4, request 19): the ensemble against the per-lane path

Same host, 2026-12-20, branch `remaining`. `zig build bench -Dprobe --
<case> workers=1 estimator=independent|multilevel`, the bench's median of 5
(ms). With `multilevel`, an operating-point batch solves the nominal point
on the incumbent's path, then iterates every lane on that point's one
factor (DECISIONS RM8).

| Case | wall per lane / shared | factor pairs | evaluations | Newton iterations at most |
|---|---|---|---|---|
| `ensemble_op` (1,024 supply samples, square-law ring) | 9.05 / 2.68 | 282,670 / 276 | 281,600 / 128,275 | 5 / 2 |
| `prelayout_bsim4_sweep` (64 lanes, BSIM4 chain; `initialiser=continuation`) | 450 / 22.8 | 378,688 / 5,917 | 390,400 / 18,900 | 61 / 2 |

No lane left the shared factor in either (every lane's record is at most
2 iterations; a lane that left would carry the incumbent's 5 or more). The
ensemble's factor time goes from 36% of its wall to 0.5%; what remains is
evaluation and assembly of every lane at each chord iteration. On the
BSIM4 sweep the nominal point takes the ladder's 61 iterations once and
the 64 lanes settle in 2 chord iterations each: 19.7 times less wall.
Kill lines (round 2, B4): lanes leaving the shared factor 0% (line: 10%);
on `tests/shared_factor.zig`'s chain the level-1 variance is 0.21 of level
0's (line: a quarter), with B4 within its error of plain Monte Carlo on
16,000 independent points.

## 22. The second review: base against head, alternated

The base (`5bd1812`) and the second review's head built as two bench
binaries and run alternately, three pairs base first and three head
first, on 2 vCPUs at load 0.8 to 1.2 (`zig-out/bin/circuit-core-bench`,
no arguments). A wall is the median of the six runs' medians; a spread
is the slowest of the six less the fastest, over the median. Eight more
alternated pairs on the four cases that moved most gave 1.009
(`postlayout_thick_dc`, `postlayout_thin_dc`), 1.012 (`prelayout_sweep`)
and 1.020 (`tran_prelayout_bsim4_sweep`, 80% BSIM4 evaluation in the
unchanged model library). docs/REVIEW.md, second review.

| Case | Base ms | Spread | Head ms | Spread | Head / base |
|---|---|---|---|---|---|
| `ac_sweep` | 8.670 | 58.6% | 9.396 | 26.9% | 1.084 |
| `cold_op_deep_chain` | 3.173 | 5.7% | 3.208 | 12.9% | 1.011 |
| `dc_sweep` | 0.247 | 8.9% | 0.244 | 8.3% | 0.986 |
| `ensemble_op` | 6.643 | 24.8% | 6.810 | 18.7% | 1.025 |
| `harmonic_balance` | 3.347 | 1.4% | 3.341 | 7.7% | 0.998 |
| `mixed_signal_counter` | 14.336 | 1.4% | 14.331 | 2.7% | 1.000 |
| `noise_one_instant` | 0.072 | 6.9% | 0.075 | 8.2% | 1.030 |
| `periodic_steady_state` | 13.825 | 4.0% | 13.742 | 15.6% | 0.994 |
| `postlayout_bsim4_dc` | 21.890 | 5.3% | 21.568 | 7.7% | 0.985 |
| `postlayout_bsim4_mesh_dc` | 618.251 | 3.3% | 630.114 | 4.3% | 1.019 |
| `postlayout_thick_dc` | 664.594 | 4.4% | 685.194 | 15.2% | 1.031 |
| `postlayout_thin_dc` | 48.196 | 12.8% | 51.641 | 14.9% | 1.071 |
| `prelayout_bsim4_large` | 190.072 | 5.7% | 190.590 | 7.9% | 1.003 |
| `prelayout_bsim4_small` | 1.675 | 2.1% | 1.680 | 9.0% | 1.003 |
| `prelayout_bsim4_sweep` | 67.464 | 4.1% | 67.775 | 13.1% | 1.005 |
| `prelayout_single_large` | 10.928 | 6.6% | 11.034 | 23.7% | 1.010 |
| `prelayout_single_small` | 0.036 | 8.2% | 0.035 | 7.2% | 0.981 |
| `prelayout_sweep` | 0.254 | 5.3% | 0.263 | 8.0% | 1.034 |
| `tran_postlayout_bsim4` | 154.084 | 9.0% | 153.012 | 15.8% | 0.993 |
| `tran_postlayout_thin` | 1095.807 | 9.7% | 1091.374 | 6.2% | 0.996 |
| `tran_prelayout_bsim4_single` | 706.140 | 10.6% | 721.413 | 13.5% | 1.022 |
| `tran_prelayout_bsim4_sweep` | 449.291 | 12.2% | 463.017 | 6.9% | 1.031 |
| `tran_prelayout_single` | 105.097 | 1.7% | 105.175 | 8.1% | 1.001 |
| `tran_prelayout_sweep` | 310.581 | 8.1% | 311.509 | 3.7% | 1.003 |
| `two_time_scales` | 37.438 | 63.3% | 37.480 | 2.8% | 1.001 |

## 23. The step-0 bug fixes, before and after (DECISIONS BA1 to BA7)

`research/hotpath/linear`'s driver, one worker, alternated processes under
the machine's lock on 2 shared vCPUs: before is the audit's own binary (the
code at c7fc7d8), after is this branch. Milliseconds, least and median of
seven runs (three for `sens` and `pss`). Answers are the driver's hash.

| Case | Before | After | Answers | Evaluations |
|---|---|---|---|---|
| `tran_chain_100` | 74.2, 78.0 | 73.6, 79.9 | same bits | same |
| `tran_post_200` | 149.6, 152.7 | 148.4, 150.0 | same bits | same |
| `op_chain_100` | 2.25, 2.30 | 2.09, 2.22 | same bits | same |
| `ac_amp_100`, AC `sens` | 1,367, 1,447; 1,057 MB | **88.5, 95.8; 66 MB** | same bits | 560,200 to 31,000 |
| `ac_amp_100`, `pss`, 100 steps | fails, 45.1 | **converges, 46.8** | | 20,500 to 20,700 |
| `ac_amp_100`, `pss`, 101 steps | 45.8, 47.9 | 46.9, 47.8 | another discrete orbit | 20,700 to 20,900 |
| `ac_amp_100`, `tf` | 1.18, 1.29 | 1.24, 1.32 | same bits | same |

The guarded assertion of `acceptStep` does not show here: this build
compares the planes at full width (0.35 to 2 cycles an entry). The 29 to 35
cycles the loop audit found are a `znver4` build's; the real-core batch is
what can show them gone. Everything but `sens` is within this host's noise.

## 24. The torn start on supply meshes (plan step 3)

2 vCPUs of one core, one worker, 2026-12-21, branch `start` at `cfffb9b`
against `audit` at `43e6a6c`. Medians of 7 runs, interleaved with stock
ngspice 45.2 (total analysis time), under the machine lock.

| Case | ngspice ms | before ms | after ms | ngspice / after | iterations before, after |
|---|---|---|---|---|---|
| `op_mesh_1k` | 175.9 | 539.7 | 40.3 | 4.37 | 41, 2 |
| `op_chain_100` | 2.00 | 2.03 | 2.02 | 0.99 | 2, 2 |
| `op_chain_1k` | 62.4 | 20.9 | 21.4 | 2.92 | 2, 2 |
| `ac_amp_100` | 18.4 | 6.17 | 5.71 | 3.22 | 4, 3 (its operating point) |

The mesh spends 18.5 ms in `symbolic` and 17.4 in `evaluate` (10 an instance).
The kill line, 5 iterations on `op_mesh_1k`, is met.

`research/starts/drops.py`: the same mesh with a load at every tap or
stiffer rails, against ngspice's own start. Worst node over ngspice's bound.

| Drop, mV | Input, V | ngspice iterations | core iterations | over the bound |
|---|---|---|---|---|
| 7e-7; 7; 23; 64 | 0 | 26; 29; 28; 26 | 2; 2; 2; 2 | 0.15 at most |
| 117; 231; 341 | 0 | 162; 245; 1,495, gmin stepping | 2; 2; 2 | 0.33 at most |
| 0.015; 64; 231 | 0.55 | 35; 39; 45 | 2; 2; 4 | 0.51 at most |
| 2.8 (100 ohm rails); 19 (1 kohm) | 0.55 | 62; 756, gmin stepping | 3; 3 | 0.52 at most |

Known cost: a loaded rail behind a regulator. No ideal source holds it, its
loads tie it to the other rail, and the start puts it there. Newton then
runs `itl4` iterations for nothing before the ladder (DECISIONS ST4):

| 6 by 6 BSIM4 grid, 10 kohm a point | From zero, 0 V; 0.55 V in | With the start |
|---|---|---|
| Source follower | 14; 15 | 8; 25 |
| Regulating loop | 18; 17 | 28; 27 |
| Inductor, no resistance (the start is refused) | 16; 12 | 16; 12 |
| Current sink under the other rail | 12; 12 | 22; 22 |

Every point is the ladder's, its rail within 10 mV of the hand solution.

## 25. The memo, the static pattern and the sweeps (plan step 3)

Same host and method as section 24, 7 interleaved runs, branch `start-next`
at `e92fe5c`; before is `audit` at `43e6a6c`. ngspice is stock 45.2.

| Case | ngspice ms, 1 worker | before | after | ngspice / after | 2 workers, after |
|---|---|---|---|---|---|
| `op_chain_100` | 2.15 | 2.13 | 1.03 | 2.09 | 0.99 |
| `op_chain_1k` | 89.8 (62 to 90 between batches) | 27.5 | 12.3 | 7.30 | 8.23 |
| `op_mesh_1k` | 184.1 | 569.3 | 21.7 | 8.49 | 20.4 |
| `dc_sweep_64` | 14.8 | 28.1 | 20.8 | 0.71 | 14.3 |
| `dc_sweep_1024` | 138.9 | 272.6 | 234.1 | 0.59 | 168.8 |
| `ac_amp_100` | 18.5 | 5.90 | 5.38 | 3.45 | |

Two workers here are two threads of one core, not a parallel result.

- **Memo** (kill line: under 2 times fewer pass evaluations). On
  `op_chain_1k` the pass evaluates 20 instances, from 5,000; on the mesh 40, from
  5,760. The two probes and Newton's two iterations are what is left, 4 an instance.
- **Static pattern.** Set-up on `op_chain_1k` 5.0 to 3.4 ms, on the mesh 17.5
  to 12.1. As cover, with the start pinned to the ladder (medians of 7; before
  is `7143450`): the mesh 678.8 to 257.3 ms, 1,176.7 to 225.2 with sparse LU pinned
  too, in 41 to 61 and 51 to 60 iterations, the worst node 2e-10 of ngspice's
  bound (kill line: a node outside it); `op_chain_1k`, which has no
  capacitors, 209.6 to 200.6.
- **Sweeps** (kill line: under 3 times ngspice). Iterations 236 to 173 and
  2,166 to 2,144, evaluations 24,998 to 17,970 and 238,964 to 216,346, answers within
  1.1e-4 V and 9e-4 V of ngspice's. **The line is not met on either sweep on
  one worker**: 86% of the time is the model at 2 to 3 evaluations a point,
  which the straight-line kernel (1A) and replay (1C) take, not the start.
- **Busy circuits** (`research/starts/busy.py`, `36773c7`): the operating point
  of each from the ladder and from P4, one worker. No node of any lies outside
  ngspice's bound from either start, so neither left a latch or a cell on
  another point.

| Operating point | iterations, ladder; P4 | evaluations a transistor, ladder; P4 |
|---|---|---|
| `ring_100`; `ring_1k` | 36; 9 and 41; 9 | 36; 41 and 41; 21 |
| `logic_100`; `logic_1k` | 32; 2 and 42; 2 | 32; 6.6 and 42; 4.8 |
| `sram_100`; `sram_1k` | 9; 5 and 8; 5 | 9; 8.9 and 8; 7.6 |
| `sampler_100`; `sampler_1k` | 22; 23 and 22; 23 | 22; 31.6 and 22; 31 |
| `op_mesh_1k`; `op_mesh_1k_shuffled` | 61; 2 and 49; 2 | 62; 5.0 and 50; 9.8 |

  The samplers lose: P4's point does not settle within `itl4` and the ladder
  runs anyway. On the shuffled mesh the memo finds fewer copies, since a
  component's wiring is hashed in the order its unknowns are numbered.

## 26. The step control on device charges, before and after (DECISIONS SC1 to SC5)

`research/vs-ngspice`'s release driver, one worker, alternated processes
under the machine's lock on 2 shared vCPUs, 2026-12-22: before is `90ee4a2`,
after `fe3764f`. Set-up and run together, milliseconds, least and median of
21 pairs at 100 transistors, 9 at 1,000, 5 at 10,000. Ratio: the median of
the pairs' own, after over before, with its quartiles. Quiet cases give the
same bits; on the busy ones the steps differ, which is the change.

| Case | Before | After | Ratio | Iterations |
|---|---|---|---|---|
| `op_chain_100` (301 pairs) | 1.937, 2.074 | 1.999, 2.153 | 1.03 (1.00 to 1.06) | 2 |
| `op_chain_1k` | 20.0, 20.6 | 20.4, 20.7 | 1.02 (0.99 to 1.02) | 2 |
| `op_chain_10k` | 266.6, 309.8 | 273.2, 284.1 | 0.99 (0.95 to 1.02) | 2 |
| `op_mesh_1k` | 39.2, 52.7 | 39.1, 52.5 | 1.00 (0.86 to 1.01) | 2 |
| `tran_chain_100` (61 pairs) | 73.5, 100.6 | 74.2, 99.0 | 1.00 (0.95 to 1.05) | 589 |
| `tran_chain_1k` | 743.4, 755.1 | 754.5, 760.8 | 1.01 (1.00 to 1.05) | 589 |
| `tran_chain_10k` | 11,954, 13,491 | 12,113, 12,482 | 0.95 (0.87 to 1.01) | 589 |
| `tran_post_200` | 146.6, 148.2 | 146.6, 148.6 | 1.00 (0.99 to 1.01) | 476 |
| `tran_post_200_shuffled` | 148.3, 154.1 | 148.4, 153.2 | 1.00 (0.99 to 1.01) | 476 |
| `tran_post_2k` | 1,565, 1,701 | 1,649, 1,806 | 1.04 (0.98 to 1.13) | 476 |
| `dc_sweep_64` | 38.3, 39.5 | 33.8, 39.6 | 1.00 (0.97 to 1.03) | 236 |
| `dc_sweep_1024` | 269.1, 280.8 | 268.6, 275.8 | 1.01 (0.97 to 1.04) | 2166 |
| `ac_cs_1001` | 0.325, 0.370 | 0.332, 0.371 | 0.99 (0.95 to 1.13) | - |
| `ac_amp_100` (61 pairs) | 5.149, 6.076 | 5.164, 5.897 | 0.99 (0.97 to 1.06) | - |
| `ring_100` | 62.4, 66.3 | 62.7, 64.2 | 1.00 (0.95 to 1.04) | 507 |
| `ring_1k` | 704.2, 745.7 | 682.2, 735.1 | 0.99 (0.97 to 1.01) | 517 to 509 |
| `ring_10k` | 6,374, 7,396 | 6,527, 7,325 | 1.03 (0.89 to 1.05) | 283 to 273 |
| `logic_100` | 144.7, 147.4 | 138.8, 140.5 | 0.96 (0.95 to 1.00) | 1165 to 1110 |
| `logic_1k` | 1,868, 2,083 | 1,807, 2,059 | 0.99 (0.85 to 1.12) | 1299 to 1180 |
| `logic_10k` | 9,726, 10,531 | 7,092, 8,648 | 0.79 (0.69 to 0.93) | 355 to 286 |
| `sram_100` | 49.1, 56.9 | 44.4, 52.8 | 0.91 (0.88 to 0.98) | 400 to 357 |
| `sram_1k` | 525.5, 571.9 | 486.7, 528.3 | 0.94 (0.92 to 0.97) | 378 to 346 |
| `sram_10k` | 6,429, 7,661 | 6,719, 6,908 | 0.92 (0.84 to 1.06) | 354 to 341 |
| `sampler_100` | 90.4, 115.2 | 88.3, 106.6 | 0.97 (0.94 to 0.99) | 651 to 625 |
| `sampler_1k` | 910.7, 955.0 | 868.9, 908.7 | 0.96 (0.92 to 0.97) | 707 to 662 |
| `sampler_10k` | 6,928, 7,511 | 6,439, 7,044 | 1.01 (0.87 to 1.07) | 342 to 311 |

**Quiet cases over 1%.** `op_chain_100`: 3%, 60 us of 2 ms, seen in both
sessions; it takes no step, so the control itself does not run there, and
the cause was not looked for (accepted). `tran_post_2k`: 4%, with quartiles
from -2 to +13% in nine pairs; neither shown nor excluded, and not split by
region. `op_chain_1k` (2%) and `tran_chain_1k` (1%) have quartiles that
reach 1.00 or below. The other quiet cases are within 1%. Four busy cases
at 10,000 transistors have spreads of 10 to 20%, so there only `logic_10k`
says anything.

## 27. The linear solver's step (plan step 4), before and after

### 27.1 The fresh factor and the matching (DECISIONS SO1 to SO3)

`research/factor`'s `factor-driver` built against c603f50 (before) and
against this branch (after), the two processes alternated three times under
the machine's lock, one thread. "Trial and fresh" is a replay whose pivots
fail followed by the pivoted factor. Least and median of three.

| Structure | Pairs before | Pairs after | Replay in tiles, us | Trial and fresh, ms |
|---|---|---|---|---|
| Supply mesh, 3,940 unknowns | 10,214,789 | 6,158,482 | 1,834, 1,861 to 1,381, 1,402 | 41.2, 41.7 to **16.8, 16.9** |
| Thick mesh, 73,731 unknowns | 146,711,603 | the same | 39,235, 42,196 to 39,644, 41,973 | 598, 614 to **351, 356** |
| RC wires, 10,994 unknowns | 10,989 | the same | 150, 158 to 149, 150 | 0.808, 0.813 to 0.937, **0.994** |

The thin case's fresh factor is dearer by a fifth: a column there has no
long L to prune, and pays for the test. It is one factor in hundreds.
The mesh's pairs fall because the order no longer depends on the node
numbers; under another numbering the old order cost up to 7 s an operating
point where the new one costs 0.7 s.

### 27.2 The thin factor in lanes (DECISIONS SO5 and SO6)

`research/factor`'s `lanes-driver` on ngspice 45.2's own matrices (round 5's
dumps), eight spread over each run, one thread, the two factors taking
turns; the least of 200 passes, microseconds, on each circuit's own
numbering. Distances are from ngspice's solutions in its own tolerances,
the worst over that numbering and 100 random ones; no pivot was refused.

| Matrices | Unknowns | General: factor, solve | Lanes: factor, solve | Sum | Plan | Worst distance |
|---|---|---|---|---|---|---|
| `tran_chain_100` | 54 | 0.90, 0.63 | 0.72, 0.28 | 1.53 to **0.99** | 121 | 3.4e-10 |
| `tran_post_200` | 1,094 | 14.71, 11.52 | 6.86, 2.71 | 26.23 to **9.57** | 521 | 3.1e-8 |
| `dc_sweep_1024` | 54 | 0.89, 0.63 | 0.71, 0.28 | 1.52 to **0.99** | 77 | 2.2e-12 |

Over the 101 numberings the plan of `tran_post_200` takes 5,027 vector
operations each time. Three runs of all of them: least 9.34 to 9.58 us,
median 9.61 to 9.62, most 14.9 to 16.4; the least of the three at each
numbering is 9.34 to 9.67, so the outliers are the host's. The kill line
is 10 us. The margin is 3 to 5% on this host.

A batch on the same tape (DECISIONS SO7), microseconds a lane, the least of
400 turns, two runs; "replay" is the general batch replay:

| Case, lanes | Tape: factor, solve | Replay, minimum degree: factor, solve | Sum | Replay, lane order: sum |
|---|---|---|---|---|
| `tran_chain_100`, 1 | 0.69, 0.26 | 0.91 to 0.96, 0.61 to 0.63 | 1.54 to 1.57, now 0.95 | 1.64 to 1.84 |
| `tran_chain_100`, 8 | 0.25 to 0.26, 0.09 | 0.18 to 0.25, 0.15 to 0.16 | 0.33 to 0.41, now 0.34 | 0.36 to 0.37 |
| `tran_chain_100`, 64 | 0.26, 0.09 | 0.23 to 0.24, 0.16 to 0.17 | 0.39 to 0.41, now 0.35 | 0.46 to 0.47 |
| `tran_post_200`, 1 | 6.55 to 6.70, 2.44 | 14.5 to 14.8, 11.2 | 25.6 to 26.0, now 9.0 to 9.1 | 29.1 to 34.3 |
| `tran_post_200`, 8 | 5.0 to 5.2, 2.1 to 2.2 | 3.6 to 3.9, 3.9 | 7.5 to 7.9, now 7.1 to 7.3 | 10.1 to 11.2 |
| `tran_post_200`, 64 | 7.6, 3.8 | 7.9 to 8.0, 6.0 to 6.1 | 14.0, now 11.3 | 26.1 to 26.3 |

Through the spine, `vs-driver` (release), the planner's lanes against
minimum degree pinned, seven alternated fresh processes, least and median
milliseconds, one worker on a shared host:

| Case | Minimum degree | Lanes | Newton iterations | Distance |
|---|---|---|---|---|
| `tran_chain_100` | 73.45, 80.79 | 73.34, 79.77 | 589, 589 | 5.2e-9 |
| `tran_post_200` | 182.80, 215.45 | 149.15, 209.43 | 476, 476 | 3.3e-9 |
| `dc_sweep_64` | 38.19, 40.06 | 37.80, 39.86 | 236, 236 | 1.1e-10 |
| `dc_sweep_1024` | 273.87, 306.46 | 270.85, 299.95 | 2,166, 2,166 | 1.9e-10 |

The factor is 8 ms of `tran_post_200` by the first table, 0.3 ms of
`tran_chain_100`: device evaluation is the rest, and this host's noise is
wider than either. On two workers the same runs show no difference either
way. The gain is the first table's; the second shows that nothing is lost.

## 28. Straight-line BSIM4 kernels in the core (round 5, item 1A; DECISIONS VK1 to VK9)

One Sapphire Rapids core (Xeon at 2.30 GHz, 2 vCPUs), release builds.

**The kernel alone**, bench n and p card with the decks' junctions, 1,024
points, ns a transistor, best of 200 passes; VerA is its own `linearize`
entry at width 1 (912 to 1,445 between runs on this shared host).

| Body | Width 8 | 4 | 2 | 1 |
|---|---|---|---|---|
| transient (I, G, Q, C) | 88 to 106 | 107 | 208 | 455 |
| static (I, G) | 55 to 66 | 68 | 130 | 293 |
| values (I, Q) | 65 to 76 | 81 | 154 | 328 |

Flags only 116 (static 76), without junctions; PTM 45 nm 129 (static 90 to
107) against 1,050 to 1,073. Largest difference from VerA, relative to the
largest entry of its group: 3e-14.

**The same core built with and without kernels**, 3 interleaved runs, one
worker, build plus run in ms, taken before the branch `start` was merged.
Points and rejections equal in every transient; waveforms within 5e-14 V
but `logic_100` (1.8e-5) and `sram_100` (2.0e-5).

| Case | VerA's path | Kernels | Ratio |
|---|---|---|---|
| `tran_chain_100` | 74.4 | 17.2 | 4.3 |
| `tran_post_200` | 209 | 71.7 | 2.9 |
| `op_chain_100` | 1.96 | 1.05 | 1.9 |
| `dc_sweep_64` | 29.7 | 4.4 | 6.7 |
| `ring_100` | 62.6 | 16.4 | 3.8 |
| `logic_100` | 180 | 39.5 | 4.6 |
| `sram_100` | 54.3 | 12.8 | 4.3 |
| `sampler_100` | 83.8 | 18.3 | 4.6 |

`tran_chain_1k` and `op_chain_1k` are left out: the build without kernels
had a fault there (VK6). The evaluate region of `tran_chain_100` goes from
62.2 to 9.4 ms here.

**The kill line is missed, by 1%.** It asks for that region under 10 ms on
one worker. 15 fresh processes at c7341a7, alone on the machine: median
10.10 ms, 9.96 to 11.13 (whole run 15.98); the 9.4 above and a 9.6 at
f09573d were single runs. The kernels stay, because whole runs gain 2 to 7
times. 10.1 ms over 589 iterations of 100 transistors is 171 ns each, where
the kernel alone takes 55 to 106: a good part of the region is not the model
and has not been split yet. The line was named for an EPYC core, where the
region was 66.8 ms and has not been measured since.

**Against ngspice 45.2** at c7341a7 (before SO8), 7 interleaved fresh
processes, the machine otherwise idle (load 0.4 to 1.4), KLU. ngspice is built without
OpenMP: **one thread**. The core: **one worker**. ngspice's analysis time
against the core's build plus run, ms, median (least to most); "Iterations"
is the core's Newton iterations beyond ngspice's.

| Case | ngspice, one thread | Core, one worker | Ratio of medians | Iterations |
|---|---|---|---|---|
| `op_chain_100` | 2.02 (1.95 to 2.11) | 0.285 (0.277 to 0.531) | 7.07 |  |
| `op_chain_1k` | 57.4 (56.7 to 59.6) | 1.61 (1.58 to 1.76) | 35.6 |  |
| `op_chain_10k` | 3,974 (2,720 to 4,696) | 19.5 (16.1 to 24) | 204 |  |
| `op_mesh_1k` | 244 (196 to 339) | 15.2 (10.6 to 16.3) | 16 |  |
| `dc_sweep_64` | 21.2 (14.8 to 22.5) | 4.02 (3.02 to 4.27) | 5.28 |  |
| `dc_sweep_1024` | 275 (208 to 314) | 51.6 (42.9 to 63.6) | 5.34 |  |
| `ac_cs_1001` | 0.932 (0.882 to 1.81) | 0.498 (0.328 to 0.86) | 1.87 |  |
| `ac_amp_100` | 24.7 (21.2 to 26.2) | 5.91 (5.24 to 10.1) | 4.18 |  |
| `tran_chain_100` | 40.4 (40 to 63.1) | 16.7 (15.2 to 22.9) | 2.42 | 0 |
| `tran_chain_1k` | 613 (584 to 737) | 147 (140 to 191) | 4.18 | 0 |
| `tran_chain_10k` | 11,697 (10,766 to 14,577) | 1,581 (1,425 to 1,980) | 7.4 | 0 |
| `tran_post_200` | 114 (108 to 176) | 41.1 (40.1 to 72.8) | 2.76 | 0 |
| `tran_post_200_shuffled` | 156 (148 to 169) | 56.2 (41.7 to 59.6) | 2.77 | 0 |
| `tran_post_2k` | 2,721 (2,402 to 4,168) | 501 (416 to 612) | 5.43 | 0 |
| `ring_100` | 36.2 (35.2 to 42.9) | 13.5 (13.1 to 16.4) | 2.68 | 0 |
| `ring_1k` | 580 (414 to 623) | 161 (121 to 173) | 3.59 | +2 |
| `logic_100` | 79.7 (75 to 120) | 30.6 (30.3 to 44) | 2.6 | 0 |
| `logic_100_m4` | 88.3 (76.3 to 121) | 33.4 (30.8 to 42.6) | 2.64 | 0 |
| `logic_1k` | 1,480 (1,127 to 2,126) | 369 (348 to 566) | 4.01 | +2 |
| `sram_100` | 27.5 (22.1 to 33.5) | 13.6 (9.63 to 18.4) | 2.02 | +7 |
| `sram_1k` | 426 (393 to 497) | 95.7 (91.3 to 113) | 4.46 | 0 |
| `sampler_100` | 72.8 (64 to 84.1) | 26.3 (26.2 to 31.2) | 2.77 | 0 |
| `sampler_1k` | 741 (614 to 1,006) | 216 (185 to 253) | 3.43 | 0 |

Every case agrees with ngspice, and every transient takes its accepted
points and rejections. The spread is wide on this shared host, up to twice
the least time, so a ratio is good to about a quarter. `op_chain_10k` is
not a ratio of kernels: ngspice falls back to gmin stepping there and the
core starts in wave order. `sram_100` and `logic_1k` take more iterations
than their entry in `compare.py` allows (SC4) and are not explained yet.

**The wave-order start against the continuation ladder pinned**, same runs,
one worker, ms (iterations): `op_chain_100` 0.285 (2) against 2.03 (142),
`op_chain_1k` 1.61 (2) against 18.0 (143), `op_chain_10k` 19.5 (2) against
361 (219), `op_mesh_1k` 15.2 (2) against 74.5 (60). It still pays with an
evaluation a tenth as dear.

The 10k busy cases were not run. The driver of that commit did not report
which path evaluated each transistor; the present one does (VK9).

## 29. A window of time steps (DECISIONS TW1 to TW10)

Commit e5fc98c, on GitHub's runners; `research/window/counts.sh`, `added.py`,
`method.py`; the whole output is `research/window/logs/github-2026-12-22-b.txt`.
**The kill line, 16 real cores, has not been run**: `research/window/real_cores.sh`
runs it in one command.

**Counts.** Rounds, then evaluations of the circuit. Accepted and rejected
steps equal the loop's in all 12 cases at every width, and the answers on 2,
3 and 4 workers are one worker's, byte for byte. `win.cpp` is round 5's prototype.

| Case | Steps; rejected | Loop: iterations | W = 4 | W = 8 | W = 16 | `win.cpp`: rounds |
|---|---|---|---|---|---|---|
| `ring_100` | 213; 0 | 507 | 142; 566 | 74; 589 | 43; 663 | 142, 74, 41 |
| `logic_100` | 419; 1 | 1,110 | 322; 1,286 | 194; 1,545 | 117; 1,857 | 322, 184, 121 |
| `sram_100` | 140; 3 | 352 | 104; 416 | 65; 499 | 42; 587 | 102, 65, 44 |
| `sampler_100` | 258; 0 | 625 | 173; 690 | 102; 803 | 62; 974 | 173, 100, 63 |
| `ring_1k` | 213; 0 | 509 | 142; 566 | 74; 589 | 43; 663 | not run |
| `logic_1k` | 416; 5 | 1,180 | 371; 1,480 | 234; 1,861 | 150; 2,342 | not run |
| `sram_1k` | 141; 3 | 346 | 106; 421 | 65; 498 | 42; 598 | not run |
| `sampler_1k` | 258; 0 | 662 | 180; 717 | 103; 814 | 68; 1,069 | not run |
| `tran_chain_10k` | 231; 0 | 589 | 159; 634 | 85; 672 | 47; 725 | not run |
| `logic_10k` | 101; 0 | 286 | 98; 388 | 61; 471 | 38; 564 | not run |
| `sram_10k` | 141; 3 | 341 | 101; 400 | 62; 472 | 41; 586 | not run |
| `ring_10k` | 113; 0 | 271 | 75; 298 | 43; 339 | 24; 362 | not run |

At W = 16 the loop's iterations are 7.5 to 12.5 times the window's rounds, for
1.23 to 1.98 times the evaluations: the ceiling of any gain. Commit 570b900 took
24 to 39% more rounds on the ring than `win.cpp`: a step that joined the
window seeded its limiting from the last published point and not from the
step before it (TW5).

**Added error**, the distance from the same grid solved to convergence, on
the testbed's 21 fast cases, `gain` and `attack` included, at W = 4, 8 and 16.
The line allows the larger of ngspice's own distance and 1% of its total
error, and the loop's steps. At 160a1b9 it **failed on 1 of 63**: `logic_100_rc`
at W = 4 accepted 418 steps for 419, its error 0.0016 of the limit. The cause
was the bound of the next step, read from the charges before the last update
(TW10). At e5fc98c, which reads them after it, 63 of 63 pass, the worst at
0.0016 of the limit: 1.3 uV on `logic_100_t50`.

**The window against the loop, both publishing the updated point** (line (a) of
`method.py`: equal steps, each as long to 1e-6 of itself): **fails**, on 21 of
63 at 10797ad, up to half a step apart, the same cause; on 6 of 63 at
e5fc98c, 7.6e-6 at most, all counts equal, on `logic_100_t50` and `logic_100_rc`.
What is left there is where Newton stops, and not another method: with Newton's
tolerances tighter and the truncation rule as it was, the longest step off is

| Case | as ngspice | 1/100 | 1/1,000 | 1/10,000 | the loop in another elimination order, 1/10,000 |
|---|---|---|---|---|---|
| `logic_100_t50`, worst of W = 4, 8, 16 | 7.6e-6 | 2.6e-9 | 3.6e-10 | 3.3e-9 | 2.9e-9 |
| `logic_100_rc` | 5.8e-6 | 1.1e-6 | 2.9e-9 | 2.7e-9 | 6.4e-11 |

It shows most in a step that ends on a breakpoint, which takes what the steps
before it left. Three lines were written on the way and none was met whole:
`leftover.py` (1e-6 at 1/100; over on `logic_100_rc` at W = 8 and 16),
`rounding.py` (within 3 times the loop's own rounding at 1/100; over on 5 of 6, so it is
not rounding) and `tighter.py` (1e-8 at 1/10,000, met on all six, and at
1/100,000, where doubles do not reach: there the loop in another order is 0.87 of a step
off itself, and `logic_100_rc` does not finish).

**The updated point in the loop, against ngspice's point** (line (b): total
error against the reference at most 1.005 times): **fails on 9 of 21**.

| Case | At its points: worst; rms | Along its lines: worst; rms |
|---|---|---|
| `latch` | 1.087; 1.086 | 1.087; 1.085 |
| `sleeper` | 1.050; 1.050 | 1.021; 1.029 |
| `crowd` | 1.028; 1.017 | 1.001; 1.013 |
| `snap` | 0.997; 0.874 | 1.028; 0.982 |
| `tran_post_200`, shuffled too | 1.003; 1.011 | 1.001; 1.011 |
| `logic_100` | 1.000; 1.008 | 1.000; 1.007 |
| `tran_chain_100` | 1.003; 1.006 | 1.002; 1.008 |
| `ring_100` | 1.006; 0.894 | 1.001; 0.921 |

On all of them but `logic_100` the two take the same grid to the last bit, so
nothing harmed it: the published values alone differ, by 38 (`tran_post_200`) to 2,460 uV
(`ring_100`), and a window's updated ones solve that grid to under 1 uV. Where the ratio is over
1, ngspice's leftover had cancelled part of the grid's own error; `latch`'s is
543 uV of some 6,200. On the other 12 the ratios run from 0.976 to 1.004.

**Indicative, shared machine, at 570b900**, whose windows took more rounds than the table above. W = 4 on 4 threads of 2 cores, loop, window
and ngspice (one thread; that build has no OpenMP) interleaved in one job,
three jobs, two on an Intel 6975P-C and one on an EPYC 7763; ratios of
medians of 5 turns (2 at 10,000 transistors), least to most of the three jobs:

| Case | Over the loop on the same 4 threads | Over ngspice, one thread |
|---|---|---|
| `ring_100` | 1.62 to 1.68 | 4.6 to 5.5 |
| `logic_100` | 1.60 to 1.63 | 4.2 to 4.9 |
| `sram_100` | 1.50 to 1.56 | 3.6 to 4.1 |
| `sampler_100` | 1.60 to 1.64 | 4.0 to 4.8 |
| `ring_1k` | 1.74 to 1.75 | 6.1 to 6.6 |
| `logic_1k` | 1.50 to 1.66 | 4.8 to 4.9 |
| `sram_1k` | 1.56 to 1.64 | 4.9 to 5.0 |
| `sampler_1k` | 1.73 to 1.77 | 5.6 to 5.7 |
| `tran_chain_10k` | 1.17 to 1.24 | 8.8 to 10.6 |
| `logic_10k` | 1.34 to 1.35 | 6.5 to 7.9 |
| `sram_10k` | 1.18 to 1.25 | 6.6 to 8.5 |
| `ring_10k` | 1.20 to 1.23 | 6.8 to 7.9 |

At 10,000 transistors the gain is smallest, because the loop's own threads
work there: it evaluates in chunks, and up to 1,000 transistors four threads
gain it nothing. This says nothing yet about 16 cores.

## 30. A session's memory kept between its runs (DECISIONS KM1 to KM4)

Commit c06bad9; `research/window/memory.py`, whose line was committed before
the code. Six equal transients in one process, glibc's defaults, one worker;
two workers read alike.

| Circuit | Faults a run on GitHub: system's memory | kept | Calls to the system a run | kept |
|---|---|---|---|---|
| `chain` | 132, then 25 to 45 | 180, then 0 | 194 | 1, then 0 |
| `wired` | 238, then 105 to 136 | 304, then 0 | 194 | 2, then 0 |
| `mesh` | 320, then 138 to 183 | 364, then 0 | 226 | 3, then 0 |
| `sram` | 226, then 84 to 96 | 256, then 0 | 147 | 2, then 0 |
| `ring` | 47, then 0 to 3 | 51, then 0 | 164 | 1, then 0 |
| `ripple` | 36, then 0 or 1 | 42, then 0 | 132 | 1, then 0 |

The answers are the same bytes. Kept memory reads 0 and 0 from the second run
on in every analysis the hot-path gate runs, there and on the reference
machine, and the gate now asks for that. The first run faults 9 to 36% more:
pieces are powers of two and long ones start on a page.

**Where the system's faults come from** (`undone_arena.sh`, the program of
10aa28e, a runner): glibc gives the top of its heap back when a run frees it.
With trimming off they fall to between 0 and 24 after the second run. The
transient's one arena made them more, as guessed: a plane an allocation
again gives `mesh` 130 for 183, `sram` 60 for 87, `wired` 73 to 103 for 106 to 136, `chain`
40 for 49.

**Time, kept over fresh**, one worker on the reference machine, alone, each
process its third run, medians over the turns (the line allows 1.02):

| Case | Ratio (least; most) | Case | Ratio (least; most) |
|---|---|---|---|
| `ring_100` | 0.996 (0.69; 1.68) | `sram_1k` | 1.001 (0.71; 1.91) |
| `logic_100` | 1.007 (0.51; 1.40) | `sampler_1k` | 1.010 (0.68; 1.43) |
| `sram_100` | 1.004 (0.63; 2.16) | `tran_chain_10k` | 0.997 (0.98; 1.09) |
| `sampler_100` | 1.000 (0.68; 1.46) | `logic_10k` | 0.872 (0.74; 1.06) |
| `ring_1k` | 0.999 (0.74; 1.29) | `sram_10k` | 1.012 (0.97; 1.03) |
| `logic_1k` | 1.000 (0.66; 1.99) | `ring_10k` | 1.013 (1.00; 1.15) |

41, 21 and 5 turns by size. A first run of 9 turns on the four smallest read 1.021 on
`sram_100`, over the line, with 0.81 to 1.40 between turns, and was repeated
for that spread. The single turns still scatter by more than a fifth, so
this says "no slower" and no more: no gain is claimed, `logic_10k`'s included.

## 31. How long a run was told against how long it took (DECISIONS FC1 to FC13)

`research/forecast/accept.py`, the 32 cases of `research/vs-ngspice`, on the
2-thread Xeon host, each run alone on it (`timed.sh`: ALONE); the program
compiled on GitHub from the commit named. The line was committed before the
first of them. Each case is told with no run of its own circuit family in the
log. Records and the last table: `research/forecast/logs/`.

| Commit; turns a case | Inside the range (line 90%) | Median width, high over low (4) | Widest (10) | Middle within 1.5x (70%) | Pick the faster, or within 5% (90%) |
|---|---|---|---|---|---|
| 0a7d1af; 3 | 29 of 32 | **5.1** | 5.9 | 24 | 29 |
| ddeb40c, the prices of FC13; 3 | **28** | 3.9 | 6.2 | 29 | **25** |
| ddeb40c again; 7 | **27** | 3.8 | 5.5 | 29 | **26** |
| f951db1, a band on the set-up; 7 | 29 | 2.6 | 7.1 | 27 | 32 |

Bold is under the line. **The last run passes all five, "inside" by one case;
the two before it failed two.** One program gave 28 and 27 in two runs, so one case is
within what this host does by itself: with nothing else of ours running, every case's
seven turns spread over a fifth, and in 25 of the 32 the middle half does too.
A quiet machine has to settle it. The cases were seen while the prices were
corrected; no circuit outside them has been told yet.

Outside in the last run: `sram_10k` (1.39 of its middle), `op_mesh_1k` (0.57: the
torn solver's 2g + 4 passes are a ceiling) and `ac_amp_100` (0.67). `logic_10k`
is inside at 0.55: its factor's pairs are priced at width 1 (request 49).
On a first day, with no run logged, 31 of 32 lie inside and the median width is 5.1.
Not tested at all: a card (none here), a window (a model), more than two
threads, circuits whose print step does not hold their steps, the borrowed
calibration on another machine. The memory told is a floor, 0.01 to 0.86 of the peak held.

## 32. The matrix without the nodes ideal sources fix (DECISIONS AS1)

**Kill line, written before the first timing.** One worker, medians of runs
that alternate `unknowns=whole` with the default: the assemble region at most
0.70 of the whole matrix's on `tran_chain_1k` and at most 0.80 on
`logic_10k`; no case's whole run more than 2% slower. Any difference in
accepted steps, rejected steps or iterations on the testbed's cases kills it,
and so does an answer that moves by more than the added-error limit (the
larger of ngspice's own distance and 1% of its total error, gain and attack
included). The campaign's loop gave 0.29 to 0.34 on the chain and 0.53 to
0.56 on `logic_10k`, but it dropped the held rows; the core pulls them for
the source currents, so less is expected.

**Verdict: met.** Commit 7d9fd1b, programs compiled on GitHub for this
processor (`program.sh`), one worker, alone on the machine
(`research/assembly/runs.py times`: 61, 31 and 11 turns; load 1.0 to 1.4).
The clock of this host moves by up to a factor of two, so the figure is the
median over turns of one turn's ratio, default over `unknowns=whole`; the
ratio of the least times beside it. `mesh_100` keeps the whole matrix and so
shows the noise.

| Case | Assemble | of the least | Factor | Solve | Whole run | of the least | Factor operations |
|---|---|---|---|---|---|---|---|
| `tran_chain_100` | 0.66 | 0.66 | 0.72 | 1.04 | 0.94 | 0.94 | |
| `tran_chain_1k` | **0.64** | 0.63 | 0.68 | 1.06 | 0.94 | 0.94 | 0.55 |
| `tran_chain_10k` | 0.59 | 0.64 | 0.67 | 1.01 | 0.91 | 0.94 | 0.48 |
| `tran_post_200` | 0.88 | 0.88 | 0.92 | 1.11 | 0.96 | 0.96 | 0.82 |
| `tran_post_2k` | 0.91 | 0.89 | 0.93 | 1.21 | 0.97 | 0.98 | 0.84 |
| `ring_1k` | 0.64 | 0.63 | 0.66 | 1.01 | 0.93 | 0.93 | 0.48 |
| `sampler_1k` | 0.71 | 0.72 | 0.58 | 0.92 | 0.94 | 0.93 | 0.42 |
| `logic_1k` | 0.78 | 0.79 | 0.96 | 1.01 | 0.94 | 0.97 | 0.90 |
| `logic_10k` | **0.71** | 0.78 | 0.93 | 0.95 | 0.88 | 0.95 | 0.96 |
| `sram_1k` | 0.81 | 0.82 | 0.76 | 1.06 | 1.00 | 0.99 | 0.85 |
| `sram_10k` | 0.86 | 0.81 | 1.25 | 1.18 | 1.00 | 0.98 | 1.00 |
| `opamp_open` | 0.79 | 0.80 | 0.54 | 1.05 | 0.96 | 0.96 | |
| `mesh_100` (whole both times) | 1.01 | 1.01 | 1.01 | 1.00 | 1.00 | 0.99 | |

The repeats of the 10,000-transistor cases spread by more than a fifth, in
this run and in the two before it: their ratios are good to about 0.1, and
`sram_10k`'s factor does the same operations in both runs, so its 1.25 is not
a finding. `logic_10k`'s assembly read 0.58, 0.63 and 0.71 in the three.
The solve pays for the held rows apart from the factor, and for a copy of the
vector in and out: 0.2 ms a run of 38 on `tran_post_200` and 5 of 404
on `tran_post_2k`. An inner numbering that reads the caller's vector in place
would save the copy; it was not built.

**The first version failed the line.** Its pull visited every remaining slot
through its own list of terms, also those no device stamps: 1.75 times the
whole matrix's assembly on `tran_post_200`, where wires are 83% of the slots it visits,
and a whole run 14% slower. The slots without terms are now copied in
stretches, and so is the vector.

**The assembly alone**, random staged values, median ns of 201 rounds
(`assembly-driver rounds=201`), one lane and eight; "columns" pulls the held
columns too, as a step does whose sources all move:

| Case | Ratio, 1 lane | with columns | Ratio, 8 lanes |
|---|---|---|---|
| `tran_chain_1k` | 0.64 | 1.04 | 0.60 |
| `tran_post_200` | 0.89 | 1.06 | 0.86 |
| `logic_1k` | 0.75 | 0.97 | 0.70 |
| `logic_10k` | 0.78 | 1.04 | 0.67 |
| `sram_1k` | 0.81 | 1.03 | 0.68 |
| `sram_10k` | 0.81 | 1.00 | 0.70 |

**Counts and answers.** 40 cases of the testbed, gain and attack included,
nine of them on GitHub (`runs.py counts`; commits 87c3437 and 241da11, before
the stretches, which `tests/assemble.zig` holds to the same bits; raw output in
`research/assembly/logs/`): accepted and rejected steps,
iterations and rungs equal in every one. With `unknowns=whole` the bits are
those of `main` in all 31 cases compared. The default moves the watched nodes by at most
9.1e-11 V (`logic_100`), then 2.4e-11 (`logic_100_rc`) and 4.9e-12
(`logic_100_t50`), and under 1e-13 on most; the gain cases by 0, 0 and 1.5e-12 V. ngspice's own
added error is 8.3e-4 V on `logic_100` and 1.0e-5 V on `opamp_open`, so the
share of the limit used is under a millionth. `mesh_100`, `mesh_600` and the two `op_mesh_1k`
keep the whole matrix, because N2 may tear their supply mesh.

**The long sums.** The longest list was the supply's diagonal: 13,000 terms
on `tran_chain_1k`, 115,132 on `logic_10k`, 42% and 31% of the
matrix's terms. It lies in a held column and is read only while its source moves.
What is left is the supply's own row of the residual, its current: all the
held rows together hold 3,502 terms on `tran_chain_1k`, 32,662 on `logic_10k`
(44% of the residual's terms), summed one after another. A sum in eight parts
would take an eighth of the additions' latency; its rounding error is bounded
by (n / 8 + 3) units in the last place of the sum of magnitudes, against n - 1
now, so it is the more accurate one, but it changes the bits of a published
current. Proposed, not made.

**On a card, priced and not run.** A work item a slot: the pull ends with its
longest list. An addition waits for the one before it, about 4 cycles at 1.7 GHz
(assumed), so `logic_10k`'s 115,132 terms take at least 270 us where the
testbed's price of a kernel over its 36,761 slots is about 40 us and a launch
7.5. Without the held columns the longest list of the matrix is 49 terms and the
kernel is bound by its slots; the supply's row of the residual, at most
32,662 terms, still takes up to 77 us and wants a segmented sum of its own,
another launch or the eight parts above. The elimination is worth more there
than here: about 230 us of 280 an assembly.

## 33. The held factor (DECISIONS HF1 to HF5)

**The line, written before the first run of the new solver.** In the core, one
core, one worker, back-to-back pairs of the default against `main`:
the factor and solve regions together at least 5 times less on `logic_10k`
and 1.8 times on `digital_pll`; no case of the testbed slower than 1.05 in its
whole run; accepted and rejected steps equal; iterations within 1%; the added
error within the campaign's rule on every case, gain and attack included.
`main` at the time (494a02d), for the line's sense: `logic_10k` 1,140 to 1,300 ms
in the two regions (section 32), `digital_pll` 1,247, `caravel_clocking` 1,404
(one counted run each). The campaign's program takes 94 and 211 ms in its
linear part at home, so the second line is a loose one; it is left as it was given.
The two layouts start from the campaign's settled state (`start` lines), since
neither has an operating point from a cold start.

**Every part of the line held.** Commit d9d5e79 against its `main` (caa8524 with
the `start` lines, cc66ce0); both programs built on GitHub for this processor
(`program.sh`), one worker, one Intel core, alone on the machine, back-to-back pairs (25; 11 for the
layouts, `logic_10k` and `tran_post_2k`). Median of old over new, quartiles behind:

| Case | whole run | factor and solve | now, ms, run / regions |
|---|---|---|---|
| `logic_10k` | 2.86 (2.37 to 3.27) | 11.4 (7.9 to 12.0) | 950 / 180 |
| `digital_pll` | 1.64 (1.29 to 1.98) | 3.24 (2.86 to 3.74) | 1,099 / 338 |
| `caravel_clocking` | 1.87 (1.55 to 2.43) | 3.55 (3.40 to 3.86) | 946 / 354 |
| `mesh_600` | 1.25 (1.15 to 1.34) | 1.45 (1.21 to 1.52) | 149 / 88 |
| `mesh_100` (sparse LU, no longer N2) | 1.15 (1.06 to 1.18) | 1.18 (1.10 to 1.24) | 28 / 16 |
| `sram_10k` | 1.04 (0.93 to 1.23) | the exact solver, as before | 814 |
| `ring_10k` | 1.01 (0.96 to 1.07) | the same | 520 |
| `tran_chain_10k` | 0.975 (0.90 to 1.09) | the same | 1,001 |
| the 31 others | 0.964 to 1.04 | the same | |

The large runs spread by more than 20%, so their second digit is not to be
trusted; the least times give 2.64, 1.57 and 1.80 for the first three.
The 34 cases that keep the exact solver come to 0.998 (geometric mean of the
medians): the count that rejects a held factor costs nothing that shows, since
only a matrix whose exact factor is dearer than six directions without a
single entry of L is tried at all.
*A run that was void:* `logs/times-436ad93-void-base.txt` shows those cases 2
to 3% slower and `tran_chain_10k` 11%. Its base had SC7 and its candidate had
not: `converge` read 4 ms against 27 on `ring_10k` and nothing else moved. Both
sides are now cut from one commit of `main`.

**Counts and answers** (`pairs.py counts`, on GitHub at d9d5e79; the layouts at
home with the timed program). By default the held factor runs on `mesh_600`,
`logic_10k` and the two layouts. Accepted and rejected steps equal in all 39 cases;
iterations equal but on `caravel_clocking`, 454 for 452:

| Case | directions | solves | factors made | added error, of its limit |
|---|---|---|---|---|
| `logic_10k` | 1,626 | 286 | 6 | 0.003 |
| `digital_pll` | 4,242 | 487 | 7 | 0.10 |
| `caravel_clocking` | 3,305 | 454 | 7 | 0.009 |
| `mesh_600` | 1,382 | 269, 18 of them exact | 5 | 0.005 |

The limit is 1% of the case's total error, the stricter half of the rule. No
solve fell back to f64 or to the exact factor.

**Pinned where the planner does not choose it** (`linear=held_factor`, 34
transients, gain and attack included): steps equal everywhere, iterations
within 0.33% (`chain_analog` 915 for 912, `logic_100_t50` 931 for 928), every case inside
its limit, but three use much of it: **0.86 on `logic_100_t50`, 0.73 on
`logic_100_rc`**, 0.55 on `latch`; the fourth, `chain_analog`, uses 0.07. Two small digital circuits with long
or loaded steps leave the pin little room, and it is no faster there: a pin for
tests and for matrices the prices misjudge, not a choice for small circuits.

Raw output in `research/held/logs/`. Not measured: more than one worker (the
sweeps run on one), another maker's processor, `mgmt_protect`.

## 34. The held factor on several cores (DECISIONS HF6)

**The line, written before the first line of its code.** On two real cores of a
runner, both programs in one job, back to back: the factor and solve
regions together at least 1.6 times faster on two workers than on one on
`logic_10k`, `digital_pll` and `caravel_clocking`; one worker within 3% of
section 33's program in the same two regions; the answers of one, two and more workers equal bit
for bit; steps, iterations and added error under section 33's line. The team's
size may move no bit, so whatever a sum is cut into is fixed by the circuit.
What is known beforehand: the campaign's program (`ba0ac25`, one top over all parts) goes from 100.3 to
69.1 ms on `logic_10k` in the same part of its run, 1.45 times, and 1.64
and 1.63 on the layouts, on an EPYC 9V74. The line on `logic_10k` therefore asks for more than has been seen.

**The line failed on two workers and held on the rest.** First form (c6f1a77 against
87766a5, one runner, nine turns, factor and solve): one worker 1.03, 0.99, 1.00
of the solver before on `logic_10k`, `digital_pll`, `caravel_clocking`; two over one
1.36, 1.53, 1.40 where 1.6 was asked. The lead kept it, since nothing was slower.
What was found in it (a trace of the sets on one worker): the rows above the parts, a tenth of L's
entries, took a third of the sweeps, one row at a time. HF7 is the repair.

**With HF7** (202e2814 against the same tree with the old solver, `crew-before`;
`cores.sh`, nine turns in one job, two real cores; the pins, bits and steps equal
on one and two workers in every case):

| Factor and solve | one worker, before over now | one over two workers |
|---|---|---|
| | Xeon 6975P-C / Xeon 8573C | the same |
| `logic_10k` | 1.23 / 1.24 | 1.00 / 1.00 |
| `digital_pll` | 1.20 / 1.21 | 1.09 / 1.13 |
| `caravel_clocking` | 1.18 / 1.18 | 1.12 / 1.15 |
| `mesh_600` | 1.45 / 1.44 | 0.97 / 0.99 |

No EPYC came up for whole runs. The solver alone on recorded systems (the tree
before the last merge) gives one over two 1.44 and 1.50 on an EPYC 9V74, 1.56 and
1.61 on a 9V45 (`logic_10k`, `digital_pll`), 1.11 and 1.19 on the 6975P-C.
So the line is nearly met on one maker's processors and missed on the other's,
where a second worker buys nothing on `logic_10k` and costs 1 to 3% on `mesh_600`.

*One worker at home* (55a81d98, alone on the machine, 11 and 25 pairs): 1.20, 1.17, 1.14
on the three, whole runs 1.02, 1.04, 1.04; `tran_chain_10k` 0.99. The small and middle cases
that keep the exact solver read 0.97 to 1.01, in a run that others disturbed by a quarter of a core.
*Counts* (71 runs on GitHub, by default and with the held factor pinned): steps equal, iterations
within 0.33%, no fallback, no solve chosen exact; the pin's shares of the limit
as in section 33 (0.87, 0.75). The two layouts at home at 55a81d98: 0.10 and 0.009.

**Who writes the matrix's values matters little.** The solve alone, milliseconds, the
values clean in its cache, written by the same core just before, by the other:

| | `logic_10k` | `digital_pll` |
|---|---|---|
| Xeon 6975P-C | 51.1 / 53.4 / 56.6 | 141.6 / 148.9 / 151.8 |
| Xeon 8573C | 65.5 / 67.9 / 70.0 | 181.3 / 186.7 / 190.2 |
| EPYC 9V45 | 54.8 / 56.5 / 57.3 | 154.6 / 158.2 / 160.7 |

With two workers it makes no difference who wrote what, and with values nobody
wrote two take 51.0 ms on the 6975P-C where one takes 51.1. By the trace two
should take some 32. What is left is the exchange between the two in every
direction: up to 92 lines of the other's vector for a product on `logic_10k`, and
the meetings. That is inferred, not measured.

**A meeting and a line between two cores** (two workers raise a flag each and wait for the
other's, then read lines the other has just written, scattered; 20,000 rounds, twice a runner): a round with no lines
takes 0.08 us on an EPYC 9V45, 0.09 on a 9V74, 0.13 on a 7763 and 0.30 on a Xeon 6975P-C;
101 lines add 0.5, 0.7, 0.6 and 2.0 us (`logs/ping-*.txt`). A direction on two workers has two meetings,
a wait at the top of the tree each way, and by estimate some 200 lines that cross: at these prices some
4 us on that Xeon and 1 on the 9V45, where one worker takes some 35 us a direction of `logic_10k`.
That is over a third of the 10 to 12 us a direction that the Xeon loses against the trace; the rest is not found.

**The trace** (one worker, the longest path over the sets and rows of as many units,
meetings and the crossing of lines not in it; Intel at 2.3 GHz at home; milliseconds of all / path, the making of the factors apart):

| Units | 1 | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|
| `logic_10k` | 74 | 78 / 47 | 78 / 31 | 84 / 24 | 87 / 20 |
| `digital_pll` | 194 | 204 / 119 | 214 / 80 | 234 / 64 | 260 / 59 |
| `caravel_clocking` | 191 | 204 / 126 | 210 / 79 | 222 / 62 | 304 / 66 |

**With HF8** (43dc0e4e against 36b73fd5, eleven turns on one EPYC 7763, two real cores,
`logs/cores-43dc0e4e.txt`; bits equal on one and two workers): one worker, before over now, in
factor and solve 1.000 on `logic_10k` and 0.996 on `mesh_600`, whole runs 0.999 and 0.997, so HF8's
line (within 1%) holds. One over two workers: factor and solve 1.30 and 1.28, whole runs 1.58 and 1.16.
The solve alone gains 1.42 and 1.31, the factor region 1.10 and 1.19.

**What the core lacks for more than two cores**, by counts, until there are 16. Milliseconds of one
worker at home on `logic_10k` / `digital_pll`, by ticks (one counted run), against the 74 / 194 of its sweeps, products and sums:

1. *The symbolic step is serial:* 80 / 58, of which nested dissection 37 / 29, the system 26 / 16, minimum
   degree 15 / 11; the trial of a held factor and its cut 15 / 18 more. At 16 workers this is
   more than all directions together (20 / 59 by the trace). Where the held factor is chosen, the dissection was for nothing.
2. *The making of factors gains 1.10 on two* (above): of its 33 / 47 the operating point's exact factor not counted,
   the matrix of branches is 15 / 18, and of that copying its planes and `branches` (6 / 8) are serial; the
   elimination by nodes (11 / 19) and the layout (4 / 6) are shared, but wait at the nodes above the parts.
3. *The path through the nodes above the parts:* the trace's 16 units take 20 / 59 where a sixteenth of the
   work would be 5 / 12. From 8 to 16 `digital_pll` gains 1.08 and `caravel_clocking` nothing.
4. *Lines that cross:* at 16 units a product reads 194 / 113 lines of the others' for 20 / 15 of its own. At 0.6 us for 101 lines on an
   EPYC that is some 1.1 us a direction where the path has 12; on the Xeon 6975P-C, 2.0 us for 101, some 4.
5. *Two meetings a direction,* each a wait of all for the last: 0.1 to 0.3 us for two workers, unknown for 16.
6. *Alone on one worker:* a factor of a solve's own matrix and its sweeps (long steps), the f64 second
   try, `partsOf`'s bound of 16 parts.

*Not measured:* more than two real cores.

## 35. Replay on a budget (DECISIONS RB1 to RB4)

Measured with the pin `bypass=budget`; chosen by the plan from 500 transistors on since 23 December (RB6). Lines, prices and logs: `research/replay/README.md`.

**Counts and error**, commit 582ec73, on GitHub's runners (`counts.py`), against the testbed's `a-timed`: evaluations equal to
0.1% on all 25 cases (0.01% at 10,000 transistors), steps and rejections equal to the loop's, the added error at most a tenth of
its limit (`opamp_open`), gain and attack included. The two layouts, at home: `a-timed`'s evaluations to 0.001%, the loop's steps, 0.011
and 0.005 of the limit.

**Whole runs**, 582ec73, reference machine, alone, one worker, the third run of a process, loop and replay alternating, medians
of 11 pairs' ratios (least; most):

| Case | Loop, ms | Replay, ms | Loop over replay | Woken |
|---|---|---|---|---|
| `tran_chain_10k` | 1,006 | 509 | 2.08x (1.49; 2.54) | 0.2% |
| `logic_10k` | 1,036 | 621 | 1.40x (1.26; 2.06) | 12% |
| `ring_10k` | 486 | 378 | 1.30x (0.93; 1.73) | 30% |
| `sram_10k` | 722 | 603 | 1.21x (0.85; 1.83) | 41% |
| `caravel_clocking` | 933 | 850 | 1.10x (0.71; 1.24) | 27% |
| `digital_pll` | 891 | 895 | 1.03x (0.79; 1.72) | 35% |
| `ring_1k` | 79 | 59 | 1.45x (0.98; 1.66) | 30% |
| `logic_1k` | 265 | 200 | 1.28x (0.84; 1.76) | 28% |
| `sram_1k` | 82 | 80 | 1.19x (1.01; 1.27) | 43% |
| `sampler_1k` | 114 | 98 | 1.17x (1.07; 1.67) | 51% |
| `ring_100` | 8.6 | 7.0 | 1.22x (1.19; 1.38) | 35% |
| `sram_100` | 6.9 | 6.5 | 1.06x (1.02; 1.19) | 48% |
| `logic_100` | 20.5 | 20.2 | 1.02x (0.98; 1.09) | 60% |
| `sampler_100` | 12.5 | 12.5 | 1.00x (0.90; 1.04) | 55% |

**What a woken transistor's extra 100 ns were.** The first version (003721c) lost on `logic_100` and gained nothing on `sram_10k`:
there, by samples on a runner, replay took 424 away from the kernel and the limiter and put 406 elsewhere. 181 were packing and
learning, most of it the 24 numbers of the curvature table written one at a time; it is turned eight by eight now. Some 145 were
the updated point, a pull of the whole capacitance matrix and a scalar loop over every transistor once a step; the charges are
read off the kept lines now. 80 were the test and the carry, which stay. It was not cache misses: blocks alone changed nothing.

**Two real cores**, 559dcf3, a runner's EPYC 9V74, indicative: evaluate one worker over two 1.85x on `logic_10k`, 1.74 on `digital_pll`, 1.66 on
`caravel_clocking`, whole runs 1.26 to 1.48x, equal bits. Before, with a parallel run a card, two workers gained 1.11, 1.11 and 1.00 there.

**The line fails on one part.** Asked: at least 1.4x on `logic_10k` (1.40: met, with nothing to spare), 1.4x on `digital_pll`
(1.03: **not met**), 1.5x on the chain and 1.15x on `ring_10k` (met), no case slower than 1.03 (met). On `digital_pll` evaluation is
some 0.4 of 1.4 s, by a probed run that others disturbed, so 1.4x would have needed it nearly free; and a woken transistor costs
2.7 plain evaluations at 10,000 transistors (277 ns against 100; 1.25 up to 1,000), so a third woken gives most of the
saving back. Why it costs more there is not known. The spreads are this machine's: single pairs differ by up to a factor of two.

**Chosen by itself, and on what it had not seen** (branch `replay-on`): the loop's steps on `digital_pll_use`, `caravel_clocking_use`, `c_chip`, 30,000
transistors of logic and rings, 100,000 of a chain, and 19 fast cases at tolerances ten times tighter and looser; added error at most 0.025 of ngspice's own distance on the
large ones, 0.79 at worst (`opamp_open`, looser). The default against `bypass=none`, one worker, alone: 1.03x (`mesh_600`) to 3.33x (`tran_chain_1k`), no case slower; no size slower from 200 transistors up.

**A step's own work** (DECISIONS RB7, `research/rest/README.md`): whole runs take 0.967 of their time on one worker and 0.943 on four over
the audit's decks (Zen 2), the same bytes, with less code. The first form's line asked 0.55 of a step's own rows, got 0.74 to 0.80, and failed.

## 36. The assembly by groups of eight slots (DECISIONS GA1)

**Kill line, written before the first timing.** The assemble region of a whole
run, one worker, medians of back-to-back pairs against `main` (82c330f): at
most 0.45 of `main`'s on `tran_chain_10k`, at most 0.55 on `logic_10k` and
`sram_10k`. Two workers on two real cores: the new assembly at least 1.6 times
as fast as on one. No case's whole run slower beyond the noise of `mesh_100`.
The same bytes as `main` in every case and at every worker count; one byte kills it.
The campaign's loop gave 0.45 to 0.69 for the grouping alone once the
sources were out (`research/campaign/machine/REPORT.md`), but it had no rail rows.

**The step bound and the convergence test: their own line, written before
their first timing.** Same runs, same pairs: the `converge` region at most 0.35
of `main`'s and the `step_control` region at most 0.50 on `logic_10k`, one worker;
on two real cores each at least 1.5 times as fast as on one; no case's whole
run slower beyond the noise; the same bytes at every width and worker count.
Reasons: the test compares some 54,000 pairs of doubles one at a time, and
eight numbers with eight divisions a vector give each charge's bound where only the
smallest is wanted.

**Result: the first line holds on one core and fails on two; the second fails
but for its bytes.** `main` ff762ae against a451769, the last without it; both built by `program.sh`, one worker,
one Intel core, alone on the machine, 11 pairs (25 for the small cases, 6 for the two `_use`); medians of new over
old, quartiles for the assembly (`regions.py`, `logs/home-ff762ae.txt`). Answers, steps and iterations are the
same bytes in all 14 cases.

| Case | assemble, ms before, after | assemble | step_control | converge | symbolic | whole run |
|---|---|---|---|---|---|---|
| `tran_chain_10k` | 146, 65 | **0.40** (0.37 to 0.48) | 0.78 | 0.39 | 1.06 | 0.91 |
| `logic_10k` | 149, 77 | **0.52** (0.50 to 0.56) | 0.61 | 0.39 | 1.02 | 0.88 |
| `sram_10k` | 137, 64 | **0.43** (0.41 to 0.47) | 0.69 | 0.33 | 1.06 | 0.87 |
| `ring_10k` | 72, 34 | 0.48 (0.47 to 0.50) | 0.70 | 0.38 | 1.04 | 0.90 |
| `digital_pll` | 363, 213 | 0.56 (0.54 to 0.58) | 0.78 | 0.39 | 1.04 | 0.85 |
| `caravel_clocking` | 255, 130 | 0.53 (0.45 to 0.72) | 0.65 | 0.34 | 1.06 | 0.88 |
| `digital_pll_use` | 1,472, 754 | 0.52 (0.50 to 0.55) | 0.66 | 0.37 | 1.03 | 0.79 |
| `caravel_clocking_use` | 2,377, 1,300 | 0.53 (0.52 to 0.66) | 0.66 | 0.38 | 1.07 | 0.80 |
| `logic_1k` | 56, 25 | 0.44 (0.40 to 0.46) | 0.59 | 0.36 | 1.10 | 0.87 |
| `tran_chain_1k` | 13.8, 4.9 | 0.36 (0.34 to 0.38) | 0.54 | 0.33 | 1.07 | 0.86 |
| `tran_post_2k` | 90, 57 | 0.60 (0.57 to 0.64) | 0.78 | 0.30 | 1.16 | 0.87 |
| `logic_100` | 3.7, 1.8 | 0.49 (0.48 to 0.50) | 0.65 | 0.56 | 1.18 | 0.89 |
| `tran_chain_100` | 1.45, 0.64 | 0.44 (0.43 to 0.44) | 0.62 | 0.63 | 1.13 | 0.88 |
| `op_chain_10k` | 0.56, 0.62 | 1.09 (1.00 to 1.14) | | 0.53 | 1.02 | 1.01 (1.00 to 1.03) |

The clock of this host moves: milliseconds of two cases do not compare, the ratios do. Grouped, as first
built, the operating point ran 1.02 to 1.03 times as long; its slots are only listed now (GA3).

**With replay** (`bypass=budget`, pinned; at ff762ae the plan still leaves it out, "has not met its oracle"),
11 pairs, `logs/home-ff762ae-replay.txt`, the same bytes; on `digital_pll` and `logic_10k` also on two workers:

| Case | assemble, ms before, after | ratio | whole run | assembly's share of the run now |
|---|---|---|---|---|
| `digital_pll` | 247, 125 | 0.54 | 0.83 | 20% |
| `caravel_clocking` | 354, 225 | 0.55 | 0.83 | 22% |
| `logic_10k` | 186, 82 | 0.43 | 0.80 | 16% |
| `tran_chain_10k` | 169, 78 | 0.45 | 0.77 | 19% |

**What is left against `a-timed`** (79 ms on `digital_pll`, on another day). The core sums 66 terms a transistor there
(243,208 in the matrix, 43,430 in the rows, 4,343 transistors): each of the 32 partials of G and C and each
current and charge goes to every slot it stamps by itself. `a-timed` first makes each transistor's own 4 by 4 of G + w C
and its four row entries, eight transistors at a time, and pulls those: 20 terms. And none of the layouts' rows are neighbours
(0% of one word, against 100% on the chain). Making a transistor's own block first would cut the terms to a third; it
changes the order of the sums, so the last digits, and is not built. That it closes the gap is an estimate.

**Two real cores**, GitHub runners, 7 pairs, the same bytes on one worker and two (`cores.sh`,
`logs/cores-d297d5ee.txt`); one worker over two, before and now; "alone" is the assembly by itself on cells that nobody rewrites:

| Case (processor) | assemble, one worker | in the run | alone | step_control |
|---|---|---|---|---|
| `digital_pll` (EPYC 9V74) | 0.45 | 1.41, **1.79** | 1.48, 1.93 | 1.07, 1.48 |
| `caravel_clocking` (EPYC 9V74) | 0.45 | 1.44, **1.74** | 1.55, 1.86 | 1.05, 1.49 |
| `tran_post_2k` (Xeon 8573C) | 0.56 | 1.37, **1.73** | 1.29, 1.78 | 1.07, 1.61 |
| `sram_10k` (Xeon 8573C) | 0.37 | 1.57, 1.56 | 1.67, 1.82 | 1.08, 1.66 |
| `logic_10k` (Xeon 6975P-C) | 0.45 | 1.57, 1.38 | 1.78, 1.85 | 1.10, 1.73 |
| `tran_chain_10k` (Xeon 6975P-C) | 0.37 | 1.31, 1.34 | 1.51, 1.56 | 1.10, 1.71 |

The line asked for 1.6: three of six. On an EPYC 7763 at 1e3b01c `logic_10k` gained 1.57 and the chain
1.55 (`logs/cores-1e3b01c.txt`), so the processor counts too. *What held the second core back before:* the
product with the step-size plane was split by lanes, so at one lane it ran on one worker (26% of the
assembly on `tran_post_2k`, under 1% on the MOS cases), and the slots were shared out by number, not by work. Both are
gone. *What holds it back in the run now is not known.* It is not the split, which gains 1.56 to 1.93 alone. Nor does it follow the
cells that the other core evaluated: they are 52% on `digital_pll`, which gains most, and 2 and 0% on
`logic_10k` and the chain (`research/replay/README.md`).

**The step bound and the convergence test: the line fails.** `converge` on `logic_10k` 0.39 for 0.35 (0.31 to 0.33 on
three runners), and on two cores it is slower than on one: its 2 to 4 us an iteration are not worth a second worker, and it no longer asks for one
under 16,384 unknowns. `step_control` 0.61 for 0.50. Its passes by themselves, warm, take 0.51 of the time on `logic_10k` (`logs/home-passes-8ac6b4c.txt`:
the bound 139 to 58 us, the rows' charges 27 to 4), so I read the rest as planes that left the cache since the last step; not
measured. On two cores it gains 1.48 to 1.73 where it gained 1.05 to 1.10.

**Several lanes** (the assembly alone, d3a14b4, `logs/home-lanes-d3a14b4.txt`): 0.69 to 0.90 of the old one at eight lanes, 0.70 to 0.97 at three.

**The tables** took 0.3 ms on `logic_1k` and 1.3 to 3.1 at 10,000 transistors at 8ac6b4c, which is what 9 to 12
iterations save; less since the held columns are not copied.

## 37. A transistor's own block before the slots read it (DECISIONS GA4)

**The line, committed before the first run** (`research/assembly/README.md`, 210645b8; the lead's words). One worker, at home, alone, with
replay: assembly on `digital_pll` at most 90 ms (125 before, 79 in `a-timed`); `logic_10k` no worse; no whole run over 1.02; steps and
rejections equal, iterations within 1%; the added error within the campaign's rule on every case; equal bits for any worker count and lane
width. And mine: what `evaluate` grows by counts as assembly, since blocks are formed there.

**Result: every part holds as the lead put it; my addition holds in two of four passes.** b3e418a0 against `main` 5d364c18, replay pinned
(`logs/home-b3e418a0-*.txt`), medians of 11 pairs, 25 for the small ones, 5 for the two `_use`:

| Case | `assemble`, ms before, after | ratio | `evaluate` | both together | whole run |
|---|---|---|---|---|---|
| `digital_pll` | 122, 77 | **0.63** | 1.11 | 0.90 | 0.95 |
| `caravel_clocking` | 151, 100 | 0.62 | 1.09 | 0.86 | 0.91 |
| `digital_pll_use` | 946, 496 | 0.58 | 1.08 | 0.82 | 0.88 |
| `caravel_clocking_use` | 1,501, 963 | 0.64 | 1.14 | 0.85 | 0.92 |
| `logic_10k` | 78, 52 | 0.60 | 1.13 | 0.93 | 0.98 |
| `logic_1k` | 27.1, 15.4 | 0.57 | 1.07 | 0.96 | 0.97 |
| `logic_100` | 1.84, 1.18 | 0.63 | 1.05 | 1.01 | 1.015 |
| `tran_chain_10k`, `sram_10k`, `ring_10k`, `tran_post_2k`, two short chains, `op_chain_10k` | | 0.99 to 1.02 | 0.99 to 1.01 | 0.99 to 1.01 | 0.99 to 1.011 |

The last row reads no blocks and has `main`'s bytes, as has every case without replay (`logs/home-b3e418a0-loop.txt`).
This host's clock moves, and 90 ms is a number of milliseconds. `digital_pll`, four passes of the same code but for merges:

| `main`'s `assemble` | after | what `evaluate` grew by | together |
|---|---|---|---|
| 105 | 62.6 | 12.9 | **75.5** |
| 104 | 62.7 | 13.4 | **76.1** |
| 122 | 77.1 | 18.0 | 95.1 |
| 124 | 77.8 | 18.8 | 96.6 |

So the region is under 90 at either clock, and with the evaluation's share only at the faster one. Against `a-timed`'s 79, whose figure holds its forming, the core is level at the one and
a fifth behind at the other.

**Counts and error** (`judge.sh`, `judge.py`, `logs/judge-blocks.txt`; runners). There the blocks are forced on in every circuit, and a case whose errors agree with
`main`'s in every digit counts as not judged. The 21 fast cases with `gain` and `attack`, those again at tolerances ten times tighter and ten times looser, the four of 10,000
transistors, both layouts and both decks in use: steps and rejections equal, iterations equal but for 3,074 against 3,072 on
`digital_pll_use`, the added error at most 0.057 of its limit at the default tolerances and 0.79 at the looser ones, both on `opamp_open` and
both `main`'s own to all digits shown: the two builds' errors are apart by at most 0.0006 uV. All of it ran at dc253a14; at b3e418a0, with `main` merged, fifteen of the fast cases at
the default, both layouts, both decks in use and `logic_10k` ran again.

**Two real cores** (`cores.sh` with `bypass=budget`, 7 pairs, `logs/cores-blocks-1a3cee67.txt`), one worker over two in the run:

| Case | EPYC 9V74: assemble after over before, one worker | gain of the second core, before, after | Xeon 8573C: the ratio | gain, before, after |
|---|---|---|---|---|
| `digital_pll` | 0.55 (93 to 51 ms) | 1.79, 1.78 | 0.59 (116 to 69 ms) | 1.50, 1.44 |
| `caravel_clocking` | 0.54, 0.55 | 1.75, 1.76 | | |
| `logic_10k` | 0.61 to 0.63 | 1.73, 1.66 | 0.61 | 1.46, 1.41 |
| `tran_chain_10k` | 1.00 | 1.55, 1.54 | 1.00 | 1.50, 1.50 |
| `sram_10k` | 1.01 | 1.78, 1.79 | | |

With the evaluation's growth `digital_pll` takes 58.6 ms on the EPYC and 85.0 on the Xeon. *The question of section 36, what holds the second core back in the
run*, is mostly answered: the machine. `logic_10k`, 1.38 on a Xeon 6975P-C there, gains 1.73 here on an EPYC and
1.46 on another Xeon, with one program. That agrees with `research/partition`: whose core wrote a cell costs up to 1.39x on that Xeon and hardly anything on an EPYC. It was tested on the
layouts alone; no run has shown it for `logic_10k` on a Xeon, whose reads under replay are 50% foreign and 2% in the loop.
The chain gains 1.50 to 1.55 on either and 1.56 alone: what it lacks is not lost in the run.

**Where a block is formed, measured** (`logs/home-blocks-steps.txt`; each pair back to back):

- *In the assembly, every iteration*: `assemble` 86 and 71 ms on `digital_pll` and `logic_10k`; *with the evaluation of a woken transistor, all of them only when the weight moves*: 74 and 51.
  Told the weight ahead, the carrying pass forms them all then; row entries `f + w q` there too took `digital_pll` from 0.66 to 0.60 of `main`.
- *Without replay*, every block every iteration: `tran_chain_10k` 1.06, `ring_10k` 1.06, `sram_10k` 1.04, `logic_10k` 1.03 of the whole run, `digital_pll` 0.97. Not done.
- *Where slots have neighbours*, under replay: `ring_10k` 1.05. The rule that leaves them out reads the first table.
- *Dropped*: forming a whole range where a quarter woke (`ring_10k`'s `evaluate` 1.13 for 1.10). A transistor's 20 numbers side by side (`logic_10k`'s `assemble` 0.82 for 0.63, its run 1.03).
  I had expected both to gain.

**What it costs.** The second pair of tables adds 2.9 ms to `symbolic` on `digital_pll` and 2.6 to 4 on `logic_10k`; 20 numbers a transistor of memory a lane. Neither where none is read.

## 38. New prices for held or exact (DECISIONS HF9)

**The line, written before the first run.** A direction costs about half of what it
did when HF5's prices were set. Only constants of `plan/holding.zig` may move; no clock and
no host's number enters. They are fitted on the transients of `testbed/cases.py`
and on `digital_pll` and `caravel_clocking`, each solved once by a pinned held factor and
once by the pinned exact one, one worker at home. Then they are fixed in a commit, and only then
judged, once, against `main`'s choice on the same tree, back to back:

1. no case slower than 3% in its whole run (the median of the pairs; a spread over 20% is repeated);
   a case whose plan and counts are the same on both sides runs the same code and is not timed;
2. the average better: the geometric mean over the cases whose choice moved, in whole
   runs, of the seen and of the unseen circuits each by itself;
3. the same on circuits the fit never saw: the twelve of `campaign/evaluations/own.py`, the twelve of
   `campaign/matrix/unseen2.py`, and the layouts `gpio_control_block` and `mgmt_protect`;
4. where the held factor is new: steps and rejections equal, iterations within 1%, no
   fallback, the added error under section 33's limit;
5. the timed turn repeated on another maker's processor for the cases that moved: none slower than 3%.

If (1) or (3) fails, the failure is reported and no other constants are chosen on the unseen circuits.

**The constants, and two amendments, committed before the judged run.** By the fit's own runs (`prices.py`,
`logs/collect-fit-*.json`: 36 circuits, at home and on a Xeon 6975P-C, which agree to a tenth in the ratio of
the two solvers): exact, 6.4 ns an entry and 0.105 a pair for 2.8 and 0.25 (within 0.81 to 1.26 of the measured
times of the thick matrices; the thin factor in lanes keeps its prices); a direction 0.45 ns an entry of the sweeps
and 0.33 an entry of the matrix for 1.7 and 1.4, the vectors as they were, 7 ns an unknown, which now
holds the making of the factors as well. Held anew: `mesh_100`, `logic_1k`, `logic_1k_t50`; left exact though the
held one is a little quicker: `logic_1k_rc` (1.28 in the two regions), `sram_1k` and `sram_10k` (1.05, whole runs level).
*First amendment:* one constant more. The trial of a held factor ran wherever a factor without a single entry would
pay; at the new prices it would run on `sram_10k` for nothing (some 15 ms). It is now granted 0.75 of the
matrix's entries off the diagonal, the least seen (`sram_100`, 0.76). *Second:* `digital_pll@10`, `digital_pll@30`, `caravel_clocking@10`
and `caravel_clocking@30` run beside the judged ones, for information: long steps, where a price decides in the run.

**The judged run: the line holds.** 95817354 against the same tree with the old prices (2c183ffd), one
worker, nine pairs, the program's own choice on both sides (`prices.py judge`; `logs/judge-*.txt`). At home, alone on the
machine, 13 of 66 circuits move; the other 53 have the same counts and the same bits. Before over now:

| Held anew | whole run, home | factor and solve, home | whole run, EPYC 9V74, 9V45 |
|---|---|---|---|
| `mesh_100` | 1.46 | 2.11 | 1.44, 1.44 |
| `logic_1k` | 1.03 | 1.19 | 1.03, 1.02 |
| `logic_1k_t50` | 1.03 | 1.24 | 1.04, 1.03 |
| *unseen:* `u_wired_mesh` | 1.89 | 3.03 | -, 1.72 |
| `v_wired_mesh` | 1.70 | 2.67 | -, 1.64 |
| `u_logic_2k` | 1.26 | 2.32 | -, 1.21 |
| `v_logic_1v2` | 1.05 | 1.30 | -, 1.05 |
| `v_logic_0v8` | 1.03 | 1.30 | -, 1.04 |
| `u_logic_1v0` | 1.01 | 1.10 | -, 0.99 |

Geometric means of the whole runs: at home seen 1.16, unseen 1.28; on the EPYCs 1.15 and 1.24. The slowest is `u_logic_1v0`, 0.994 (0.989 to 0.996) on the 9V45. The two unseen layouts were held before and are now, to the bit.
*Long steps, for information:* `digital_pll@10` 1.39 and `@30` 1.30, `caravel_clocking@10` 1.71 and `@30` 1.54 (1.34 to 1.58 on two EPYC 9V74), since
their lengths no longer turn exact; iterations 650 for 648, equal on `caravel_clocking`. `digital_pll@30` takes other
steps, as it does for any change (below).
*Not perfect:* in the run a third to two fifths of `logic_1k`'s solves still turn exact (494 of 1,180), and the pinned
held factor gains 1.35 there where the choice gains 1.19. I read it so: the 7 ns an unknown hold the making of the factors,
which a length that has its factor no longer pays.

*Point 4 holds* on all nine circuits held anew, with skipping on, the default since (Zen 2, 1f73dcb3; `logs/zen2-added-error.txt`): the exact solver's steps, rejections and
iterations, no fallback, and at most 0.0095 of the added error allowed (`v_wired_mesh`; the logic circuits 1e-4 and less).

**On a processor with 512 KB of L2 a core** (Ryzen 9 3950X, Zen 2, one worker, skipping on, fresh copies of the programs every turn; `logs/zen2-choice.txt`). The prices were
fitted where a core has 1 to 2 MB. Both solvers pinned beside the program's choice, on the 15 decks of `research/audit/decks.py`, the other eight above and four more: the choice loses over 3%
to a pin on **none of the 27**. The nearest are `v_logic_1v2` and `v_logic_0v8`, 0.982 and 0.983 of the time with every solve held; the lower figure of `caravel_clocking_use`, 0.980, is of the same
bits as the choice, so 2% is what this reading resolves. Old prices' time over the new ones':

| `u_wired_mesh` | `v_wired_mesh` | `mesh_100` | `u_logic_2k` | `v_logic_1v2` | `v_logic_0v8` | `logic_1k_t50` | `logic_1k` | `u_logic_1v0` |
|---|---|---|---|---|---|---|---|---|
| 1.87 | 1.69 | 1.45 | 1.40 | 1.09 | 1.06 | 1.04 | 1.03 | 0.995 |

The other pin costs 2.1 to 5.3 times the choice on the large decks that are held (`logic_10k`, `digital_pll`, `caravel_clocking`), 1.2 to 5.6 on `tran_post_2k`, the chains and the rings, which are solved exactly.

**After HF10** (held solves without gathers and with two-byte indices: `mesh_600` 0.81 of its time, `digital_pll` 0.80) the same reading on 08f86e62 finds the choice behind every solve held by
5.8% on `logic_1k`, 10.5 on `logic_1k_rc`, 4.0 and 4.2 on `v_logic_1v2` and `v_logic_0v8` (`logs/zen2-after-hf10.txt`). So an unknown is 5 ns instead of 7 (HF9, amended). Against
7 ns, one worker, 27 circuits and eight never tried on (`logs/zen2-amended.txt`), old over new where the choice or a count moves:

| `logic_1k` | `logic_1k_t50` | `logic_1k_rc` | `sram_1k` | `sram_10k` | `u_logic_1v0` | `v_logic_1v2` | `v_logic_0v8` | *never tried on:* `u_sram_10k` |
|---|---|---|---|---|---|---|---|---|
| 1.03 | 1.02 | 1.05 | 1.00 | 1.02 | 1.02 | 1.06 | 1.06 | 1.02 |

Mean 1.029, none slower than 0.997, steps, rejections and iterations the exact solver's, no fallback, at most 1.8e-4 of the added error allowed. Against the pins two of 35 are still over 3%: with every solve
held `logic_1k` takes 0.967 and `logic_1k_rc` 0.914 of the time. The line's first part fails on them.

**Beside it, before HF4 is relied on at long steps** (the lead's, on the matrix agent's
warning; written before its run). In the research program a factor of a solve's whole matrix leaves 2.0% of
ngspice's own rms error more on `digital_pll@30` than the form without one. The core
renews by default. So 120 runs of the core with `renew=25` and 120 with `renew=0`
there, `share` from 0.8e-5 to 1.2e-5 in equal steps (`research/held/renewal.py`, on
runners, every node, the reference halved until it moves by under 0.5%), read by the
matrix batch's `scatter.py`: *miss* if the mean rms error with renewal is over 0.5% of ngspice's own
more, by over two standard errors; *met* if it is under 0.5% by as much, or not over zero; else
undecided, and said so. The held factor is pinned, so that no length turns exact and hides the
question; the same 120 pairs with the program's own choice say what it does today.
On a miss renewal goes off for long steps until its cause is known.

**Read by a rule that has fallen since.** The matrix batch found that `share` moves only last digits, so that such runs stay among a few
paths of replay and `scatter.py` calls a form worse than itself (its REPORT.md, "Judged again by pairs"). Its 2.0% was that. So are these
numbers of mine, which would have passed: held pinned, 120 runs each, -1.46% (standard error 0.09%) with renewal; the program's own
choice 0.00% (`logs/renewal-*-ae1eeb1e.jsonl`). They say nothing about error. What they count stands: the old prices solved 1,090 of
1,156 systems exactly there and took 3.0 s, the pinned held factor 2.2 s with renewal and 4.2 without (16,231 directions a run for 37,734).

**By pairs, at moved tolerances** (written before any of its results was read): every tolerance times 0.998 to 0.999 and 1.001 to 1.002, 160 of them, at each
the core's exact solver, the held factor with `renew=25` and with `renew=0`; `paired.py`, its rule: *met* where the mean difference in rms error
is under 0.5% of ngspice's own by two standard errors. Held with renewal against exact is what the new prices change on such a deck; against
`renew=0`, what renewal does.

**The reading: met** (Zen 2, 1f73dcb3, skipping on; `logs/pairs-zen2.jsonl`, 160 tolerances, `digital_pll@30`; the reference's last halving moved it by 0.53% of ngspice's
error, at 1/128 of the longest step). Difference in rms error, in % of ngspice's own, with its standard error:

| | rms | worst | the same steps in |
|---|---|---|---|
| held with renewal, less exact | +0.016 (0.030) | -0.130 (0.087) | 146 of 160 |
| held with renewal, less held without | -0.069 (0.073) | -0.101 (0.078) | 133 of 160 |

The program's own choice there is the held factor in all 160, to the bit. So neither the new prices nor renewal add error on long steps, and
renewal takes 15,000 directions a run where 38,000 are needed without. (`renew=0` came from a build with the constant of `shelf.zig` changed.)
