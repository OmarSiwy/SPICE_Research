# Device evaluation

Verdicts in depth: [kernels](verdicts/10a-device-evaluation-kernels.md), [arithmetic](verdicts/10b-device-evaluation-math.md), [evaluating less](verdicts/10c-device-evaluation-less.md), [the contract](verdicts/10d-device-contract.md). Rows: [ideas.tsv](ideas.tsv). Ids below are the ledger's.

## The answer

1. **Compile, do not interpret.** The model compiler turns BSIM4 into one straight-line vector body per *shape* of card: no branch, no table, no call. 76 to 87 ns a transistor instead of 900 to 1,111 (prototype, two CPUs), at the accuracy of VerA's own code.
2. **Then evaluate only what moved.** A device whose terminals moved at most 1 µV keeps its linear model; the others are packed into full vectors of 8. 3.5x to 218x fewer evaluations on quiet circuits, 1.4x to 2x on busy ones (prototype).
3. **Then store only what the matrix needs:** 24 values a transistor, not 142.
4. **Never evaluate to accept a step.** The last iterate already holds everything.

These four multiply. The first is on branch `vera`, the third partly; the second and fourth are planned.

## Where the time went

One BSIM4 evaluation, n card, points in every region ([r5 evaluation, 1. Where](sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), prototype, Sapphire Rapids, one core):

| Step | ns |
|---|---|
| VerA through the library, width 1 (what `main` runs) | 900 to 1,050 |
| VerA at width 8, all points in one region: the ceiling of sorting | 267 |
| Straight line, source arithmetic, zeros and ones folded, vector `exp` and `log` | 137 |
| One reciprocal a divisor, constants merged: 143 divides become 66 | 94 |
| Partials by vertex elimination | **78** |
| DC body, no charges | **51** |

The whole device stage (gather, limit, evaluate, carry back, store) is 86 to 97 ns from 8 devices up. ngspice's C takes about 580 ns, stamps included.

What remains of 76.5 ns: divides 15.7, `exp` 9.4, `sqrt` 8.7, `log` 6.6, arithmetic and memory 39.5, which is about its floor (substitution, prototype).

## What to do

**Build the kernel** (r5-eval-K1 to K5; [r5 evaluation, 3. K1 to K5](sources/r5/evaluation/REPORT.md#3-k1-to-k5-how-to-build-it)). Example: [`kernel_lanes.zig`](examples/kernel_lanes.zig).

1. Fix the shape: the card's flags and which of its values are 0 or ±1 on every card. n and p share one.
2. Make every bias-dependent branch a select on each value it defines. Loops run on constants only.
3. Take potentials against the source: 3 inputs; the source's row and column are minus the sums of the others.
4. Hash-cons, fold `x*0` and `x*1`, share `1/b`. Constant arithmetic goes to a set-up program, 288 constants a card.
5. Partials: eliminate vertices in greedy Markowitz order; keep a select outermost ([`vertex_elimination.py`](examples/vertex_elimination.py)).
6. Emit bodies for transient, DC, values only, `accept` and `limit`, at widths 1, 2, 4, 8.
7. Table-free `exp` (Taylor, degree 13) and `log` (fdlibm) from IEEE operations and FMA, so every width gives width 1's bits.

**Admission, in order:** a full shape (78 ns); the same flags without folded values (107 ns); VerA's path. A card whose folded value differs is refused by the kernel's own set-up.

**Guard:** one test that the gathered voltages are finite. A NaN gate voltage otherwise gives 6.0e-13 A ([r5 check, 6. Evaluation K1](sources/r5/check/REPORT.md#6-evaluation-k1), measured).

**Replay, device side** (r5-R1; [r5 timeloop, 2.1 R1](sources/r5/timeloop/REPORT.md#21-r1-first-order-replay), [r5 small, 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1)). Example: [`replay_device_side.c`](examples/replay_device_side.c). The time loop's side is in `04-transient-and-time.md`.

- Keep `x_ref`, `f_ref`, `q_ref`; `g` and `c` stay in their cells.
- Quiet if every terminal moved at most `vntol` (1 µV), Vds kept its sign, and nothing was limited. Then `f = f_ref + g dv`, `q = q_ref + c dv`.
- Otherwise append to the pending list and evaluate it in vectors of 8. Lists fill 78 to 90% of the lanes: 95 to 112 ns an evaluation with gather and scatter (measured).
- The test costs 8 to 11 ns a device, 18 at 10,000 devices.
- **Models declare their kinks.** Without the Vds rule the error was 5.2e-8 V; with it 3.9e-13.
- **No pre-summed matrix of skipped devices** (US 10,002,217; the owner's rule O-BA).

**Acceptance** (r5-F2). BSIM4's 22 state fields are a path sum that telescopes; dropping them changes charges by at most 4.1e-14 relative. No evaluation at acceptance: runs x0.89 to 0.93 (in a copy of the core). Prove the property a model with random states ([`path_latch.py`](examples/path_latch.py)).

**Staging** (r5-S2, r5-S3). One column a terminal quantity: 3 currents, 3 charges, 9 conductances, 9 capacitances. Nodes held by grounded sources leave the matrix; their branch current is still tested. Example: [`root_staging.py`](examples/root_staging.py). ngspice's step bound reads the charge of each node, which the row charges give.

**Oracle.** Width N equals width 1, bit for bit. Against VerA: 1e-9 on currents, charges and conductances, 1e-6 on capacitances, floors of 1e-18 A and 1e-15 S near Vds = 0, and 60-digit arithmetic where the two differ. Inputs must include NaN, infinities and ±4 V.

## What we measured

| Claim | Number | Basis | Source |
|---|---|---|---|
| Kernel, Zen 4, one core | 80.5 ns [79.7, 86.2] at width 8; 143.4 at width 4; VerA 1,111 | prototype, 13 runs | [r5 real-core batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Kernel in VerA's fork | 84 ns against 892; within 2e-13 of `evalQ` | fork's benchmark (f7a83675) | branch `vera`, `../vera-fork` |
| Kernel at 100 / 200 / 1,000 devices, 16 threads | 2.06 / 2.24 / 12.1 µs, against 8.48 / 16.4 / 81.3 on one | prototype, real cores | [r5 real-core batch, The BSIM4 kernel](sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median) |
| 14 classes of 4,096 points | currents 1.9e-13, conductances 1.3e-13 | measured by the check | [r5 check, 6. Evaluation K1](sources/r5/check/REPORT.md#6-evaluation-k1) |
| PTM 45 nm card, 7 free nodes; PSP103 | 136 ns; 164 against 1,450 | prototype | [r5 evaluation, 1. Where](sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go) |
| Evaluation's share of a run today | 63 to 86%, except AC 12% and the mesh 10% | in core, one worker | [r5 loop audit, 2. Heavy](sources/r5/audit-loops/REPORT.md#2-heavy-functions-and-their-shares) |
| Replay on `tran_chain_100`, `tran_post_200` | 29% and 5.8% of evaluations left | prototype, two authors | [r5 small, 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| Replay on random logic; with parasitics; SRAM | 50%; 73%; 53% left | prototype | [r5 timeloop, 2.1 R1](sources/r5/timeloop/REPORT.md#21-r1-first-order-replay) |
| `evalQ` against `eval` plus `q` | 1.64 to 1.72x (BSIM4), 1.89 to 1.96x (PSP103) | measured, audited | [r4 audit, Changes](sources/lead/round4-AUDIT.md#changes-to-the-brief-verified) |
| Values-only over full, VerA | 0.56 to 0.62 (BSIM4), 0.67 to 0.72 (PSP103) | measured, audited | [r4 audit, Changes](sources/lead/round4-AUDIT.md#changes-to-the-brief-verified) |
| Store order in the library | 1,241 to 872 ns | in core | [bottlenecks, 2. Ranked](../../research/bottlenecks/REPORT.md#2-ranked-fixes) |

Round 4's own PSP103 ratios (0.54 to 0.65; 2.05 to 2.08) did not reproduce; the audit's stand above.

## Closed, and why

- **Sorted batches** (r5-W11): planned at x0.45, measured 0.75 to 1.24x when built.
- **Card known to the compiler** (r5-eval-const): 0%; IEEE rules forbid the folding.
- **Reverse mode** (r5-eval-reverse): 2,136 operations against 1,515.
- **Approximate reciprocals** (r5-eval-rcp): 80 against 75 ns.
- **Tables** (r1-tables): 192 loads against 368 instructions.
- **Bit-equal bypass** (r3-P1, r3-P2): solver noise changes the bits; 0.06 to 4.7% skipped.
- **Vectorising only the calls** (es-lane-eval, es12-M5): most of the work is outside them.
- **Values-only iterates** (r3-P3): 22% at most now, and the owner's rule on accuracy numbers.
- **Self-heating power MOSFET** (SH-vdmos): ngspice's three versions disagree; no oracle.

## Open

Ordered by what I would test first.

1. **Kernels for a real library's cards** (kernel-real-cards). None of SkyWater's 921 transistor cards has one, and none loads: the model's declared ranges refuse them first. Three shapes may serve most of them (estimated).
2. **In-core time of the kernel**, iteration counts and grids: not reported when this was written.
3. **PSP103's kernel was removed on branch `vera`** with no reason recorded (r5-eval-PSP).
4. **Mixed cards in one vector** (r5-eval-K2) measured free, but the library still takes one card a run.
5. **`G + αC` in the kernel conflicts with replay** (r5-eval-GaC), which needs `C` alone. No source says so.
6. **Parameter derivatives** (dev-dfdp) block sensitivity, mismatch and B4. The kernel's graph makes them reachable by reverse mode.
7. **f32 first iterates** (r5-eval-f32): closed on quiet circuits; re-judge on busy ones.
8. **Voltages of tens of volts** slow the kernel 2 to 3x, probably subnormals (r5-check-denormal).
9. **Kinks from the compiler:** the selects of the graph already list them (r5-kink).
10. **Flicker noise** waits on one signature (V18).
11. **Contradiction, settled by the later measurement:** r5 `evaluation` closed per-device skipping for kernels by argument; the check measured the combination and it works.

**Added 2026-12-24: the bipolar has kernels** ([kernel-bipolar](verdicts/10a-device-evaluation-kernels.md#kernel-bipolar-kernels-for-the-gummel-poon-bipolar-taken)), and a kernel's reference is stored only where the model has it ([reference-entries](verdicts/10a-device-evaluation-kernels.md#reference-entries-the-references-row-and-column-only-where-the-model-has-them-taken)). So has the diode ([kernel-diode](verdicts/10a-device-evaluation-kernels.md#kernel-diode-kernels-for-the-junction-diode-taken)). MOS1 to 3 have eight ([kernel-old-mos](verdicts/10a-device-evaluation-kernels.md#kernel-old-mos-kernels-for-mos1-mos2-and-mos3-taken)). BSIM3 has none.

**Added by the check, 2026-12-22: 36 of ESpice's 86 models do not run in the core,** every FinFET model among them ([BN-Models](verdicts/10d-device-contract.md#bn-models-which-production-models-the-core-can-run-open)). 17 of them wait for one hook, `setupInstance`.

## Where it lives in the code

`main` at 12c8d9b, branch `vera` at 3fef1d0 (2026-12-22). By the owner's order of that day no new optimisation item starts before round 6 has judged the architecture.

| Part | Module | State |
|---|---|---|
| Contract, families, five hand-written models | `src/device/model/contract.zig`, `family.zig`, `models/` | built |
| VerA mapping | `src/device/vera/`, `src/device/model/vera_map.zig` | built |
| Straight-line kernels, DC body, seed, DC pattern | branch `vera`: `src/device/vera/kernel.zig`, `build/shapes.zig`; `../vera-fork` | building, PLAN 1A |
| Root staging | branch `vera`: `src/device/assembly/staged.zig` | building, PLAN step 2 |
| Replay | none; `src/solver/nonlinear/bypass.zig` holds the bit-equal bypass | PLAN 1C |
| No evaluation at acceptance | `src/device/assembly/root.zig` `acceptStep` still evaluates | PLAN step 2 |
| Step bound on device charges | `src/device/assembly/step_charges.zig` | built |
| Self-heating, flicker, `df/dp` | none | missing |

## References

- Markowitz elimination for derivatives, [arXiv 2605.24280](https://arxiv.org/pdf/2605.24280): forward mode 1.63x the optimum, greedy 1.12x (cited by r5 `evaluation`).
- [OSDI 0.3](https://openvaf.semimod.de/osdi/osdi_v0p3.pdf): set-up split from evaluation, one instance a call. [OpenVAF performance](https://openvaf.semimod.de/docs/details/performance/): 6% slower than ngspice's hand-written BSIMSOI.
- [Xyce/ADMS guide](https://xyce.sandia.gov/?p=121): the author marks bias-independent code by hand.
- IBM MCAST, [abstract only](https://research.ibm.com/publications/design-adaptive-device-modeling-in-model-compiler-for-efficient-and-accurate-circuit-simulation): design-specific models, up to 10x.
- US 7,574,342 (Cadence, 2005), US 10,002,217 (Primarius), US 6,577,992: summaries read, not the claims in full; no legal conclusion. See `14-references-and-patents.md`.
- fdlibm's `log`; uops.info for divider timings (ESpice 12).
- ngspice 44.2 and later sources for limiting, charge tests and self-heating ([ESpice 17, 1. What ngspice](sources/espice/17-self-heating.md#1-what-ngspice-computes)).
