# 03 The operating point and Newton's iteration

Starts, ladders, sweeps, acceptance, and every idea for fewer iterations. Verdicts in depth: [verdicts/03](verdicts/03-operating-point-and-newton.md). Runnable: [newton_limiting.py](examples/newton_limiting.py), [wave_order_start.py](examples/wave_order_start.py).

## The answer

1. **A better start beats a better solver.** Tear the supply nets at their nearest source (<<r5t-R2>>), solve the stages in signal-flow order (<<r3-P4>>) with a memo of solved ones (<<r5s-S4>>), then run ordinary Newton under the ordinary test. Chains to 10,000 transistors and a supply mesh take 2 iterations; ngspice takes 26 to 412.
2. Where the start is refused or does not settle in `itl4` (10) iterations, climb ngspice's ladder from zero (<<dec-C1>>), each lane alone.
3. Newton itself stays SPICE's: junction and MOS limiting, prediction by a line, acceptance by a second iterate, and the point *last linearised at* published (<<dec-pub>>).
4. **In a transient, no trick on Newton's rate is worth much**: 2.06 to 2.8 iterations a step against a floor of 2. What could pass the floor is skipping the confirming iterate where it is provably idle (<<r5t-C7>>), or one-solve methods (<<r1-A14>>).
5. Sweeps run warm, in segments started by the wave order (<<dc-warm>>).

## What to do

**The start** ({dec:ST1}, {dec:RM5}, {pr:P4. SCC}, {sm:S4: a memo}).

1. Evaluate all devices at two probe points. Keep the Jacobian entries that are nonzero at either: that is the DC graph.
2. For every net of resistors, give each node the voltage of its nearest source by resistance; ground is a source. Hold a node only while its conductance to neighbours held at the same source outweighs everything else on its row. Take held nodes out of the graph.
3. Match equations to unknowns, find strongly connected components, level them.
4. Refuse where one component past 64 unknowns holds over half the circuit.
5. Solve level by level, each component by its own Newton. Memo key: cards, wiring, boundary voltages. Within `vntol` of a solved one copy it; otherwise start from the nearest.
6. Run Newton on the whole circuit with a limit of `itl4`. On failure begin the ladder from zero.

**Admission**: devices that stage at least 64 outputs on average ({dec:RM6}); on cheap models the pass costs more than it saves, up to 11 times.

**The ladder**: plain Newton (`itl1`), gmin stepping with an adaptive factor, source stepping; the last solve of every rung is the unmodified circuit. Nodesets are one diagonal entry each (<<br-nodeset>>).

**The iteration** ({A01:1. The algorithm}, {dec:C6}, {dec:C7}).

- Evaluate at the limited voltage; refuse any iteration a limit moved.
- Accept when every unknown moved less than `reltol max(|new|, |old|) + vntol` (`abstol` for currents), sources' currents included, on the second iterate or later.
- One finiteness test on the gathered voltages: the new kernel turns a NaN gate into a finite current ({ck:1. Corrections}).

**Sweeps** (branch `start`; `main` has segments of 32 points): at most 64 segments of 4 points or more where the wave order starts them, 32 points otherwise; no slope between points; a failed warm point goes to the start after `itl4`.

## What we measured

| Case | ngspice | Core | Basis |
|---|---|---|---|
| Iterations, chains of 100; 1k; 10k | 30; 101; 412 | 2; 2; 2 | core {vs:7.} |
| `op_chain_10k`, 1 worker | 3,002 ms | 261 | core, same |
| `op_mesh_1k`, iterations; time | 26; 176 ms | 2; 40 ms (before: 41; 540) | core {ben:24.} |
| Mesh with 7 to 341 mV of drop | 26 to 1,495 | 2 to 4 | core, same |
| `op_chain_100`; `op_mesh_1k` with memo and static pattern | 2.15; 184 ms | 1.03; 21.7 | core, branch `start`, its BENCH section 25 |
| Pass evaluations, `op_chain_1k`; mesh | | 5,000 to 20; 5,760 to 40 | same |
| Busy starts, ladder against wave order: rings, logic, SRAM | | 8-42 against 2-9 iterations | same |
| The same, samplers | | 22 against 23: a loss | same |
| Loaded rail behind a follower | | 15 from zero, 25 with the start: a loss | branch `start`, its decision ST4 |
| `dc_sweep_1024`, evaluations a transistor a point | 2.1 | 9.1 cold lanes; 2-3 warm; 0.047 with replay | core; prototype {sm:Sweeps} |

| Newton in a transient | Number | Basis |
|---|---|---|
| Iterations without; with linear; quadratic prediction, chain | 682; 589; 519-526 | {tl:3. The deaths}, {sm:3. Candidates} |
| Second update over tolerance, median: post-layout; chain | 0.018; 1.14 | {tl:1. Candidates} |
| First iterate already within tolerance | 17 of 231 steps | same |
| Limits' own refusals | 3 of 355; 5 of 1,185 | core {vs:8.} |
| Rounding alone moves the mesh's count from a poor start | 41 to 53 for a 1e-12 change of resistors | {ck:3. Runtime} |

| Hard starts on toys, evaluations an instance | 50 stages | 2,000 stages | 1,000 gates |
|---|---|---|---|
| Wave order | 4 | 4 | 8.8 |
| Clamp of 0.3 V a node | 10 | fails | 92 |
| gmin; source stepping | 113; 396 | fails; 432 | 176; 1,531 |
| Pseudo-transient; arc length | fails; 88 | fail | 379; 271 |

Source: {pr:3. Hard operating points}; the limiting there was a simplified port, so its ladder columns are pessimistic ({a3:4. Overclaims}).

## Closed, and why

- <<r3-C1b>> accept the first iterate: a step at its error bound has a predictor that misses by construction.
- <<r5t-C8>> chord, Broyden, Anderson, ASPIN, inexact: at most 1.2x to 1.4x left above the floor.
- <<r3-A7MOS>> load-line limiting of MOS: fails on 7 of 9.
- <<cA01-ptran>>, <<r3-clamp>>: weaker starts.
- <<r5t-R3>> bit-exact copies: replaced by the looser memo.
- <<r5t-R6>> scout sweep, <<r5s-D12>> slope along a sweep: the wave-order start does it.
- <<es-JFNK>>, <<es-retry>>: closed in ESpice; both hold.

## Open

| Idea | State | Next |
|---|---|---|
| <<r5t-C7>> skip an idle confirming iterate | closed because pipelining would cover it; pipelining was not built | read US 9,002,692; count skips on busy cases |
| <<r5t-C5>> quadratic prediction | failed against ngspice's points, not against the true waveform | judge on the fine-step reference |
| <<r3-P3>>, <<r5-valuesonly>> held-factor confirm | saves at most 11% of evaluations now | owner's decision |
| <<r3-P5>> all operating points | found 3 of 3 states on toys; nothing like it in ngspice | a bandgap's dead state |
| <<cA11-MLN>> multilevel Newton | never mentioned by any round | the sampler circuits |
| <<r3-causality>>, <<r1-A7>> junctions | two-junction toys | ten bipolar decks |
| <<dec-C2>>, <<dec-C3>>, <<fid-seed>> ladder parity | missing rungs and junction start | plan step 5; branch `vera` |
| <<cA01-arc>> folds | nothing built for bistable sweeps | on demand |

**Weak evidence.** Regulated supplies were tried on a 6 by 6 grid only. Why `ring_10k` takes one iteration more than ngspice is unknown ({vs:8.}).

**Contradiction settled.** Round 3 gave the start 4 to 9 evaluations an instance and "no gain on five of nine circuits"; the core measures 2 iterations on everything feed-forward and a loss on samplers. The core's figures stand.

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| Start, supplies | `src/operating_point/waves.zig`, `supplies.zig` | built |
| Memo, shared graph, static pattern | branch `start`, `wave_graph.zig` | building |
| Ladder, nodesets | `src/solver/nonlinear/continuation.zig`, `homotopy.zig` | built, two rungs missing |
| Newton, limits | `src/solver/nonlinear/newton.zig`, `src/kernel/limit.zig` | built |
| Sweeps | `src/analysis/dc.zig` | built; kill line not met yet |
| Tests | `tests/wave_order.zig`, `tests/continuation.zig` | built |

## References

- Wei, "Large-Scale Circuit Simulation", UIUC 1982: DC by subcircuit in signal order (read in part, {pr:Sources}).
- Farrell, Birkisson, Funke, [arXiv 1410.5620](https://arxiv.org/abs/1410.5620): deflation (abstract read).
- ngspice 45.2 `niiter.c`, `cktop.c`, `devsup.c`, `dctrcurv.c`: the rules copied (read).
- Grasser, TU Wien thesis 1999, 6.2.4; US 7,302,375: junction limiting relatives (read, {li:2. Novelty}).
- Melville et al. 1993, homotopy: from memory in the collection.
- US 9,002,692 (Synopsys): Newton only where a linearity value asks (page read, {tl:Files}).
