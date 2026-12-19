# The bottleneck bench

The owner's sixth property: for each known kind of problem, one command
says where this simulator is weakest. The bench is a set of known cases in
`bench/`, a runner that drives each case through the session spine with
the probe compiled in, and a report that sets every region of the spine
beside its ceilings and names the weakest one. It adds no stage of its own:
the regions are `probe.Region`, the spine's stages, and nothing finer
(build brief 4.11).

```
zig build bench -Dprobe -Doptimize=ReleaseFast                       # every case
zig build bench -Dprobe -Doptimize=ReleaseFast -Dcase=postlayout_thick_dc
zig build bench -Dprobe -Doptimize=ReleaseFast > bench.tsv           # the TSV alone; the table stays on the terminal
```

The TSV goes to standard output and the table to standard error. Without
`-Dprobe` the bench refuses ("the probe is compiled out"), and it refuses a
Debug build, whose times measure its safety checks.

## 1. The regions and their items

Each region is one stage of the spine, opened and closed once per batch by
the spine itself (docs/ARCHITECTURE.md sections 3 and 15). Its `items` are
the stage's own unit, so `ns/item` is the stage's cost per unit of work.

| Region | Stage, as built | Item |
|---|---|---|
| `plan` | `run`: the batch's features and `plan.place` | queries placed (the lanes of the batch) |
| `schedule` | `run`: the request table, the dependency DAG, lane gathering | rows gathered |
| `symbolic` | `run`: the device layout, the technique's system (patterns, pull maps), the dense factor's shape; once per pattern | slots of the Jacobian |
| `stamp_linear` | `op.Batch.start`: the step-size planes (constant batches pulled, linear elements stamped by slot, source values); once per lane batch | slots and rows written, times lanes |
| `transfer` | host to device and back | bytes (no case runs on a card: never opened) |
| `launch_sync` | kernel launches and their syncs | launches (never opened) |
| `evaluate` | `assembly.linearize`: one region per device batch, the junction limiting (`Limit`, `Shift`) inside it (request 14, DECISIONS L3) | instances times lanes |
| `assemble` | the technique's `assemble`: the iteration plane pulled, `J = G_step + G`, the residual `G_step x + offset + f` (one matrix-vector product) | slots and rows, times lanes |
| `factor` | `dense_lu.factor` and the singular flags | multiply-add pairs, times lanes |
| `solve` | the right-hand side `-r` and `dense_lu.solve` | right-hand sides |
| `converge` | `newton.accept`: the acceptance test and the update | lanes tested |
| `step_control` | truncation error and step choice | steps (no transient: never opened) |
| `events` | event location, restarts, digital engines | events (never opened) |
| `commit_snapshot` | device state commit and restore | bytes (never opened) |
| `output` | `run.publish` through `src/output/` | bytes (the bench writes no output: never opened) |

The spine charges a lane batch's regions to its first query and the
`schedule` and `output` regions to worker 0 and query 0 (request 14); the
bench sums every region over every query and worker, so a case's numbers do
not depend on where a charge lands.

## 2. The cases

Each case is one file in `bench/` (section 5). Sizes are what the dense LU,
the only linear solver built, factors in a few seconds on the bench's host;
every case pins `.linear = .dense_lu`, as the slice's tests do, because the
planner's own choice, sparse LU with replay, is a known gap the spine
refuses (DECISIONS L1).

| Case | Win-table row | Circuit (generator) | Unknowns | Expected (research) | Status |
|---|---|---|---|---|---|
| `prelayout_single_small` | Pre-layout, single circuit | ring of 25 inverters (`ring`) | 27 | evaluate | runnable |
| `prelayout_single_large` | Pre-layout, single circuit | ring of 1,201 inverters (`ring`); the research's deck has 10k transistors | 1,203 | evaluate | runnable |
| `prelayout_sweep` | Pre-layout sweeps | the small ring at 64 supply values, one lane batch | 27 x 64 lanes | evaluate (argued) | runnable |
| `cold_op_deep_chain` | Cold operating point | chain of 200 inverters, input at mid-rail (`chain`) | 204 | converge | runnable; fails (section 4.4) |
| `postlayout_thin_dc` | Post-layout, single run | ring of 41 inverters, every wire an RC ladder of 10 segments (`ring`, `ladder`) | 453 | stamp_linear | runnable |
| `postlayout_thick_dc` | Post-layout, single run | 8 x 16 SRAM-like array on an RC supply mesh, RC bit and word lines, coupled bit-line pairs (`sram`, `mesh`) | 771 | factor | runnable |
| `ensemble_op` | Ensemble moments | the small ring at 1,024 supply draws (golden-ratio sequence, 5% either side) | 27 x 1,024 lanes | solve | runnable |
| `mixed_signal_counter` | Mixed-signal | two toggling master-slave flip-flops of NOR gates, each into an RC (`counter`) | 24 | events | known gap: the transient loop, events, a digital model |
| `two_time_scales` | Widely separated time scales | 11-stage ring fed through a 1 ms RC (`ring`, slow supply) | 14 | step_control | known gap: the transient loop with step control |
| `periodic_steady_state` | Periodic and RF | 11-stage ring (`ring`) | 13 | solve (argued from counts) | known gap: shooting, harmonic balance |
| `noise_one_instant` | Noise at one instant | 11-stage ring, whose crossing jitter is noise sampled at an instant | 13 | solve | known gap: A6 adjoint sampled noise |

Every circuit uses the five hand-written models and the builder's linear
elements only: RT is a gate's load (20 kOhm), SQL its transistor
(k = 1 mA/V^2, vth 0.5 V), CNL its output load (10 fF), on a 1.8 V supply.
Every case's evidence string cites the brief or a report; the report prints
it under the verdict.

A known-gap case builds its circuit and runs the part of its dependency
graph that exists: the operating point its transient, steady state or
noise analysis would start from. Its regions are printed, labelled as that
operating point's, and no weakest region is named for it.

The deep chain is the only case that uses `chain`: a chain of more than
eleven stages does not survive Newton's second iterate (section 4.4), so
the pre-layout and thin post-layout cases use rings, whose closed loop
keeps the iterate's Jacobian well conditioned. Both kinds were in the
research's thin decks ("chain, ring").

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
weakest; `dense LU` when the named region is `factor` or `solve` under the
dense LU, saying whether the binding is an artefact of dense LU (n^3/3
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

### 4.1 The dense LU binds every runnable case

Whatever the research expects, `factor` holds 56% to 99% of every runnable
case, because the dense LU spends n^3/3 pairs per factor whatever the
circuit. On one lane it runs at 0.35 to 0.51 ns per pair from 204 unknowns
up, which is the laptop's host-LU rate: at its ceiling, change the
algorithm, which is the sparse LU the research measured. On lane batches it
runs at 0.85 ns (64 lanes) and 1.26 ns per pair-lane (1,024 lanes of 27
unknowns, 6 MB of factors): far from its ceiling, fix the code. On the
smallest circuits (13 to 27 unknowns) it runs at 0.76 to 1.47 ns per pair,
where the per-column overhead of a short column shows. The thick case's
expected region matches, but dense LU cannot tell it from the thin case.

### 4.2 Linear elements are not restamped

In ngspice 21% to 29% of a thin post-layout deck goes to restamping the
extracted R and C every iteration (brief 2.2). Here `stamp_linear` runs once
per lane batch (1 call) and holds under 0.1% of the thin case: the
architecture's two value planes (DECISIONS L5) remove that cost. The
thin case's expected region differs for that reason as well as for dense LU.

### 4.3 Unattributed time on the smallest circuits

On circuits of 13 to 27 unknowns, 5% to 15% of wall (3 to 6 us) is in no
region: the lane batch's working planes (`op.Batch.init`, the fills in
`start`, the copy-out after the loop) and the session's set-up in
`run.run` (variable names, per-row tables, one-worker pools, the report).
From 453 unknowns up it is under 0.1%. These stages belong to no region,
which brief 4.11 calls a fault in the architecture; filed as request 16.

### 4.4 The cold operating point of a deep chain fails

Newton from zero puts every stage of the 200-stage chain into saturation at
its first step, and the Jacobian at that iterate is a lower bidiagonal with
gain 15 per stage. Its partial-pivoting pivots fall as 15^-k (worked here in
numpy from the same model: 5.3e-9 at 8 stages, 9.5e-14 at 12, condition
number 2.3e17 at 12), so the dense LU's pivot test (`pivtol` 1e-13) calls
the second iterate singular and the lane fails after one iteration. Chains
of 3 to 8 stages converge, in 7 to 45 iterations. The square-law model has
no MOS limiting (ngspice's `fetlim`, `limvds`) and the continuation ladder
is not built (DECISIONS L8), so this case's weakest point is convergence,
as the research expects; it is a known-gap test in `tests/bench.zig` and
request 15.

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
`error.CountsMoved`. The same property is a test (`tests/bench.zig`, 1, 2
and 3 workers, two repeats each), which runs with the probe in under
`zig build test -Dprobe=true`; with the probe out the same suite checks
that the bench refuses, that the spine compiled into the test binary holds
no `ledger.Recorded` symbol, and that every count is zero.

## 7. The first report

Run on 2026-12-19 at 22:04 UTC on the bench's host: an unidentified cloud
"Intel(R) Xeon(R) Processor @ 2.30GHz", 2 cores (1 thread each, AVX-512),
L2 4 MiB, 8 GB of memory shared with other agents; Linux 6.18; Zig 0.17.1;
`zig build bench -Dprobe -Doptimize=ReleaseFast` at the commit that added
this file. Times on this host moved by up to 1.45x between containers in
the research (brief 2.0); the spread column says how much they moved here.

```
bench: 2 workers, fast build, machine file: the reference laptop's host LU rate (brief 2.2); no calibration run; 1 warm-up and 5 timed runs per case

cold_op_deep_chain  (Cold operating point; stages=200)
  runnable; queries 1, failed 1, Newton iterations at most 1; unknowns 204; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 2.356 ms, median of 5, spread 5.7% (2.328 to 2.463 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            93.2%         2        5618228        0.391       2.1960    6.9%          0.400     0.98x      12.3601        0.18
  symbolic           2.0%         1            805       59.379       0.0478   59.2%              -         -            -           -
  solve              2.0%         2              2    22974.500       0.0459   43.2%              -     0.25x       0.1831        0.25
  assemble           0.5%         2           2018        5.586       0.0113    4.5%              -         -            -           -
  evaluate           0.5%         5           1000       10.860       0.0109    4.5%              -         -            -           -
  stamp_linear       0.2%         1           1209        4.562       0.0055   14.9%              -         -            -           -
  schedule           0.0%         1              1     1092.000       0.0011   22.6%              -         -            -           -
  converge           0.0%         2              2      425.000       0.0009   39.6%              -         -            -           -
  plan               0.0%         1              1      283.000       0.0003   32.2%              -         -            -           -
  unattributed       1.5%                                             0.0359
  weakest   not named: 1 of 1 lanes failed (at most 1 Newton iterations), so the regions time a run cut short; the failure is the weakest point | expected converge
  evidence  brief 2.5 (win table, cold operating point): ngspice takes 291-390 iterations at 1,000 stages and 1,511 at 200 stages with a mid-rail input; brief 2.2 (round-4 oracle): the operating point is 26-30% of a 10k chain's run (193 iterations, gmin stepping); brief 4.11: cold operating point on a deep chain, converge and Newton iterations

ensemble_op  (Ensemble moments; stages=25 samples=1024)
  runnable; queries 1024, failed 0, Newton iterations at most 6; unknowns 27; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 57.690 ms, median of 5, spread 4.0% (56.111 to 58.416 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            83.1%         6       38098944        1.258      47.9258    4.5%          0.400     3.14x      27.9392        1.72
  solve              8.0%         6           6144      755.459       4.6415   18.4%              -     1.41x       3.2846        1.41
  evaluate           3.4%        13         332800        5.925       1.9718   10.7%              -         -            -           -
  assemble           3.3%         6         798720        2.390       1.9093    1.5%              -         -            -           -
  converge           0.9%         6           6144       82.826       0.5089    9.3%              -         -            -           -
  schedule           0.3%         1           1024      180.342       0.1847   63.5%              -         -            -           -
  stamp_linear       0.3%         1         158720        0.999       0.1585   40.8%              -         -            -           -
  symbolic           0.0%         1            103      164.883       0.0170   13.1%              -         -            -           -
  plan               0.0%         1           1024        3.798       0.0039   20.4%              -         -            -           -
  unattributed       0.6%                                             0.3683
  weakest   factor: 83.1% of wall, 3.14x the machine file's rate: far from its ceiling, fix the code | expected solve: differs
  dense LU  an artefact of dense LU, which spends n^3/3 pairs per factor whatever the circuit's structure; the sparse LU the research measured is a known gap
  evidence  brief 4.11: an ensemble, schedule and solve; brief 2.5 (register item 4): B4 is multilevel Monte Carlo on a shared factor, where each sample is a solve on the nominal factor

mixed_signal_counter  (Mixed-signal; flip_flops=2)
  known gap; queries 1, failed 0, Newton iterations at most 22; unknowns 24; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 0.122 ms, median of 5, spread 3.1% (0.122 to 0.126 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            59.4%        22          95128        0.764       0.0727    0.7%          0.400     1.91x       0.0190        3.82
  assemble           9.9%        22           2706        4.470       0.0121    3.8%              -         -            -           -
  solve              9.0%        22             22      501.636       0.0110    1.2%              -     4.35x       0.0025        4.35
  evaluate           7.7%        45           1162        8.134       0.0095    2.3%              -         -            -           -
  symbolic           6.2%         1             99       76.606       0.0076   27.8%              -         -            -           -
  converge           1.5%        22             22       81.318       0.0018    4.3%              -         -            -           -
  schedule           0.6%         1              1      720.000       0.0007   12.2%              -         -            -           -
  stamp_linear       0.6%         1            143        4.804       0.0007   14.0%              -         -            -           -
  plan               0.1%         1              1      120.000       0.0001   37.5%              -         -            -           -
  unattributed       5.1%                                             0.0062
  weakest   not named: known gap, it needs the transient loop and its events (src/solver/integrate/, src/events/) and a digital device model; the regions above are its operating point's | expected events
  evidence  brief 2.2 (ESpice's own answer): events are slow because of locating the event, the integrator restart after it (order 1, the next step cut to a tenth) and one global timestep; brief 4.11: mixed-signal, a clocked flip-flop into an RC, events

noise_one_instant  (Noise at one instant; stages=11)
  known gap; queries 1, failed 0, Newton iterations at most 6; unknowns 13; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 0.019 ms, median of 5, spread 85.9% (0.018 to 0.035 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            30.1%         6           3900        1.465       0.0057    2.2%          0.400     3.66x       0.0029        2.00
  symbolic          20.4%         1             47       82.106       0.0039   34.2%              -         -            -           -
  assemble          10.0%         6            360        5.247       0.0019   14.1%              -         -            -           -
  evaluate           9.0%        13            143       11.888       0.0017   11.6%              -         -            -           -
  solve              7.7%         6              6      243.500       0.0015    4.8%              -     1.96x       0.0007        1.96
  schedule           3.5%         1              1      664.000       0.0007   23.5%              -         -            -           -
  converge           2.1%         6              6       67.833       0.0004   21.6%              -         -            -           -
  stamp_linear       2.0%         1             71        5.296       0.0004   17.6%              -         -            -           -
  plan               0.7%         1              1      134.000       0.0001 10261.2%              -         -            -           -
  unattributed      14.5%                                             0.0027
  weakest   not named: known gap, it needs A6 adjoint sampled noise: the transient loop, a trajectory store and transposed solves; the regions above are its operating point's | expected solve
  evidence  brief 2.5 (register item 3): A6 adjoint sampled noise; RESEARCH-challengers-v2 A6 and circuit-sim-by-hand complexity/01 section 1.4 (A05, transient adjoint): one forward run, then one backward sweep of transposed solves, O(T_s z_LU)

periodic_steady_state  (Periodic and RF; stages=11)
  known gap; queries 1, failed 0, Newton iterations at most 6; unknowns 13; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 0.019 ms, median of 5, spread 7.6% (0.019 to 0.020 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            29.3%         6           3900        1.439       0.0056    5.4%          0.400     3.60x       0.0029        1.96
  symbolic          20.6%         1             47       83.830       0.0039   19.2%              -         -            -           -
  assemble          10.1%         6            360        5.392       0.0019   22.7%              -         -            -           -
  evaluate           9.1%        13            143       12.154       0.0017    6.8%              -         -            -           -
  solve              7.6%         6              6      243.833       0.0015    5.9%              -     1.97x       0.0007        1.97
  schedule           3.4%         1              1      653.000       0.0007    6.3%              -         -            -           -
  converge           2.1%         6              6       68.167       0.0004    7.8%              -         -            -           -
  stamp_linear       2.0%         1             71        5.338       0.0004    6.3%              -         -            -           -
  plan               0.6%         1              1      118.000       0.0001   16.1%              -         -            -           -
  unattributed      15.2%                                             0.0029
  weakest   not named: known gap, it needs periodic steady state: shooting and harmonic balance (src/solver/steady/) on the transient loop; the regions above are its operating point's | expected solve
  evidence  circuit-sim-by-hand complexity/01 section 1.4 (A08): matrix-free shooting costs, per Krylov iteration, a period of triangular solves over the stored factors; round-3 timescales report 3.2: 4 shooting-Newton iterations and 4-11 GMRES iterations per solve. Argued from counts, not timed

postlayout_thick_dc  (Post-layout, single run; rows=8 columns=16)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 771; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 365.107 ms, median of 5, spread 37.7% (361.918 to 499.611 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            98.9%         6      914845470        0.395     361.0737   37.7%          0.400     0.99x     670.8867        0.54
  solve              1.0%         6              6   614337.667       3.6860   46.0%              -     1.41x       2.6155        1.41
  assemble           0.1%         6          27408        7.325       0.2008   60.8%              -         -            -           -
  symbolic           0.1%         1           3797       51.453       0.1954   58.9%              -         -            -           -
  evaluate           0.0%        13           4896       16.357       0.0801  124.6%              -         -            -           -
  stamp_linear       0.0%         1           5592        4.793       0.0268  331.4%              -         -            -           -
  converge           0.0%         6              6     3087.667       0.0185  102.5%              -         -            -           -
  schedule           0.0%         1              1     6116.000       0.0061   26.6%              -         -            -           -
  plan               0.0%         1              1     3384.000       0.0034   48.5%              -         -            -           -
  unattributed      -0.1%                                            -0.1834
  weakest   factor: 98.9% of wall, 0.99x the machine file's rate: at its ceiling, change the algorithm | expected factor: matches
  dense LU  the research's region, but dense LU spends n^3/3 pairs per factor whatever the circuit's structure, so it cannot tell thick from thin
  evidence  brief 2.2: post-layout with dense fill, the host LU is at least 50-76% of wall (ESpice per-step-speed.md section 2); round-4 oracle: the factor is 62% of the transient on SRAM 10k; brief 4.11: post-layout thick, factor

postlayout_thin_dc  (Post-layout, single run; stages=41 segments=10)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 453; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 66.426 ms, median of 5, spread 8.8% (66.145 to 72.004 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            98.5%         6      185304180        0.353      65.4387    8.7%          0.400     0.88x     135.8897        0.48
  solve              1.2%         6              6   134173.667       0.8050   12.6%              -     0.89x       0.9029        0.89
  assemble           0.1%         6          11100        6.386       0.0709    7.4%              -         -            -           -
  symbolic           0.1%         1           1397       48.348       0.0675    3.8%              -         -            -           -
  stamp_linear       0.0%         1           2301        5.501       0.0127   18.0%              -         -            -           -
  evaluate           0.0%        13            533       22.250       0.0119   54.7%              -         -            -           -
  converge           0.0%         6              6     1139.667       0.0068   60.1%              -         -            -           -
  schedule           0.0%         1              1     4446.000       0.0044   43.9%              -         -            -           -
  plan               0.0%         1              1     2039.000       0.0020   99.3%              -         -            -           -
  unattributed       0.0%                                             0.0056
  weakest   factor: 98.5% of wall, 0.88x the machine file's rate: at its ceiling, change the algorithm | expected stamp_linear: differs
  dense LU  an artefact of dense LU, which spends n^3/3 pairs per factor whatever the circuit's structure; the sparse LU the research measured is a known gap
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): on thin decks (chain, ring) factor plus solve is 20-23% and 21-29% goes to restamping extracted R and C every iteration; brief 4.11: post-layout thin, stamp-linear and assemble

prelayout_single_large  (Pre-layout, single circuit; stages=1201)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 1203; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 1773.018 ms, median of 5, spread 2.5% (1760.163 to 1804.425 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            99.3%         6     3477644430        0.506    1759.8364    2.4%          0.400     1.27x    2550.2726        0.69
  solve              0.6%         6              6  1872465.333      11.2348    9.9%              -     1.76x       6.3677        1.76
  assemble           0.1%         6          36060       29.232       1.0541    4.1%              -         -            -           -
  symbolic           0.0%         1           4807       67.857       0.3262   75.0%              -         -            -           -
  evaluate           0.0%        13          15613       13.033       0.2035   37.5%              -         -            -           -
  stamp_linear       0.0%         1           7211       18.857       0.1360   28.8%              -         -            -           -
  converge           0.0%         6              6     4057.000       0.0243   49.7%              -         -            -           -
  schedule           0.0%         1              1     5076.000       0.0051   33.7%              -         -            -           -
  plan               0.0%         1              1     3496.000       0.0035   14.7%              -         -            -           -
  unattributed       0.0%                                             0.1941
  weakest   factor: 99.3% of wall, 1.27x the machine file's rate: at its ceiling, change the algorithm | expected evaluate: differs
  dense LU  an artefact of dense LU, which spends n^3/3 pairs per factor whatever the circuit's structure; the sparse LU the research measured is a known gap
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is 77-81% of the pre-layout transient at 10k transistors; brief 4.11: pre-layout single at 10k, evaluate

prelayout_single_small  (Pre-layout, single circuit; stages=25)
  runnable; queries 1, failed 0, Newton iterations at most 6; unknowns 27; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 0.056 ms, median of 5, spread 2.3% (0.055 to 0.056 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            55.9%         6          37206        0.836       0.0311    1.0%          0.400     2.09x       0.0273        1.14
  symbolic          12.6%         1            103       67.932       0.0070   13.1%              -         -            -           -
  solve              7.3%         6              6      675.833       0.0041    3.9%              -     1.26x       0.0032        1.26
  assemble           7.0%         6            780        4.995       0.0039    3.5%              -         -            -           -
  evaluate           5.4%        13            325        9.215       0.0030    6.6%              -         -            -           -
  schedule           1.3%         1              1      752.000       0.0008    1.2%              -         -            -           -
  stamp_linear       1.3%         1            155        4.587       0.0007    8.2%              -         -            -           -
  converge           1.1%         6              6      103.833       0.0006    6.1%              -         -            -           -
  plan               0.3%         1              1      140.000       0.0001   25.7%              -         -            -           -
  unattributed       8.0%                                             0.0044
  weakest   factor: 55.9% of wall, 2.09x the machine file's rate: far from its ceiling, fix the code | expected evaluate: differs
  dense LU  an artefact of dense LU, which spends n^3/3 pairs per factor whatever the circuit's structure; the sparse LU the research measured is a known gap
  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)
  evidence  brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is 83-88% of the pre-layout transient at 1k transistors and 77-81% at 10k; brief 4.11: pre-layout single, evaluate

prelayout_sweep  (Pre-layout sweeps; stages=25 points=64)
  runnable; queries 64, failed 0, Newton iterations at most 6; unknowns 27; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 2.488 ms, median of 5, spread 3.9% (2.459 to 2.555 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            81.5%         6        2381184        0.851       2.0276    4.1%          0.400     2.13x       1.7462        1.16
  assemble          12.3%         6          49920        6.107       0.3048   12.5%              -         -            -           -
  solve              3.3%         6            384      211.279       0.0811   19.5%              -     0.40x       0.2053        0.40
  evaluate           1.3%        13          20800        1.581       0.0329    6.5%              -         -            -           -
  symbolic           0.4%         1            103      100.786       0.0104   10.5%              -         -            -           -
  converge           0.3%         6            384       19.284       0.0074    6.5%              -         -            -           -
  schedule           0.3%         1             64      110.531       0.0071   23.6%              -         -            -           -
  stamp_linear       0.2%         1           9920        0.511       0.0051   26.6%              -         -            -           -
  plan               0.0%         1             64        6.500       0.0004   18.5%              -         -            -           -
  unattributed       0.5%                                             0.0113
  weakest   factor: 81.5% of wall, 2.13x the machine file's rate: far from its ceiling, fix the code | expected evaluate: differs
  dense LU  an artefact of dense LU, which spends n^3/3 pairs per factor whatever the circuit's structure; the sparse LU the research measured is a known gap
  evidence  brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single circuit's stages once per batch with the lanes as the inner axis, so it is expected to bind where the single circuit binds: evaluate (brief 2.2, 77-88% on ngspice). Argued, not measured

two_time_scales  (Widely separated time scales; stages=11)
  known gap; queries 1, failed 0, Newton iterations at most 9; unknowns 14; linear dense_lu (pinned by the caller), width w4, workers 2
  wall 0.026 ms, median of 5, spread 1.8% (0.026 to 0.027 ms)
  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est
  factor            36.9%         9           7371        1.324       0.0098    1.1%          0.400     3.31x       0.0036        2.71
  symbolic          14.8%         1             50       78.200       0.0039   10.3%              -         -            -           -
  assemble          10.8%         9            576        4.955       0.0029    4.2%              -         -            -           -
  evaluate           9.3%        19            209       11.804       0.0025    3.2%              -         -            -           -
  solve              8.8%         9              9      259.333       0.0023    3.3%              -     2.71x       0.0009        2.71
  schedule           2.5%         1              1      660.000       0.0007   10.9%              -         -            -           -
  converge           2.3%         9              9       67.333       0.0006   12.0%              -         -            -           -
  stamp_linear       1.5%         1             76        5.197       0.0004   32.4%              -         -            -           -
  plan               0.5%         1              1      138.000       0.0001   29.7%              -         -            -           -
  unattributed      12.6%                                             0.0033
  weakest   not named: known gap, it needs the transient loop with error-based step control (src/solver/integrate/); the regions above are its operating point's | expected step_control
  evidence  brief 4.11: an oscillator with a slow envelope, step control; brief 2.2: step bookkeeping is 16-20% of a transient outside the Newton phases (ESpice perf_research README)
```

The TSV rows of one case:

```
case	region	calls	items	median_ns	min_ns	max_ns	ns_per_item	share	rate_ns_per_item	ceiling_distance	estimate_ns	actual_over_estimate
prelayout_single_large	plan	1	1	3496	3487	4001	3496.0000	0.0000	-	-	-	-
prelayout_single_large	schedule	1	1	5076	4322	6032	5076.0000	0.0000	-	-	-	-
prelayout_single_large	symbolic	1	4807	326187	290334	535062	67.8567	0.0002	-	-	-	-
prelayout_single_large	stamp_linear	1	7211	135979	104919	144141	18.8572	0.0001	-	-	-	-
prelayout_single_large	evaluate	13	15613	203482	195268	271511	13.0329	0.0001	-	-	-	-
prelayout_single_large	assemble	6	36060	1054103	1016687	1059776	29.2319	0.0006	-	-	-	-
prelayout_single_large	factor	6	3477644430	1759836390	1747443528	1790207767	0.5060	0.9926	0.4000	1.265	2550272582	0.690
prelayout_single_large	solve	6	6	11234792	10946820	12056087	1872465.3333	0.0063	-	1.764	6367720	1.764
prelayout_single_large	converge	6	6	24342	22133	34243	4057.0000	0.0000	-	-	-	-
prelayout_single_large	unattributed	-	-	194111	-	-	-	0.0001	-	-	-	-
prelayout_single_large	wall	-	-	1773017958	1760162867	1804425306	-	1.0000	-	-	-	-
```
