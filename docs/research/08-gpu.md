# Cards

State: 2026-12-25. Reasoning per idea: [runtime and evaluation](verdicts/08a-gpu-runtime-and-evaluation.md), [factor and solve](verdicts/08b-gpu-factor-and-solve.md), [placement](verdicts/08c-gpu-placement.md). Index: [ideas.tsv](ideas.tsv).

## The answer

1. **A transient's window of steps runs on a card**, whole, with `evaluate=cuda` (docs/DECISIONS.md TW12, [cg-couple](verdicts/08b-gpu-factor-and-solve.md#cg-couple-the-window-solved-at-once-krylov-over-all-steps-small-blocks-as-preconditioner-taken-in-the-core)): every step the CPU window's. Against four cores of a Ryzen 9 3950X an H100 takes 0.40 and 0.34 of the time on two layouts of 4,300 and 4,600 transistors, 0.74 to 0.93 on logic and memory of 10,000; an RTX 3070 0.80 and 0.77, and 1.15 to 1.45 ([record](../../research/campaign/card/core/README.md)). **On an extracted memory of 162,890 transistors that writes a word and reads it back, an H100 takes 20.6 s and the RTX 3070 47.5 (56.1 before its long rows were cut, which the H100 has not run), for four cores' 136** ([paid run](../../research/campaign/card/core/paid/README.md)); over its own host's 8 cores that H100 is worth some 3 times, by an estimate. The first 78 steps of the same circuit lose on both: the held inverses must earn their making. A process's first run costs up to 0.4 s more. Nothing is chosen for a card yet: it has no price. The first path's 31 kernels, which no simulation reached, are out ([CORE-CUT](verdicts/08c-gpu-placement.md#core-cut-the-first-card-path-out-of-the-core-taken)).
2. A card pays for one thing: **evaluating very many devices in one launch, with the data staying on the card**. Kernel time is flat up to about 4,096 elements, and copies cost more than 16 host cores spend evaluating.
3. The batch comes from lanes (sweeps, Monte Carlo, corners) or from 10,000 transistors and more. One small circuit has no batch. A window of time steps gives it one, but the sweep in time is a floor: even an infinitely fast card gains only 1.5 to 1.8x over the same window on 16 cores ([WIN](verdicts/08a-gpu-runtime-and-evaluation.md#win-a-window-of-time-steps-as-the-cards-batch-taken-planned-for-cards-loop-written-never-run-on-one), modelled). **So for one circuit: under about 10,000 transistors, no card.** That holds for a window swept step by step. Solved at once ([cg-couple](verdicts/08b-gpu-factor-and-solve.md)) the sweep is gone, and a layout of 4,343 transistors gains (2026-12-23).
   Lanes from runs: of a small circuit they need no card, since 16 cores are done in a second or ten; of a layout they are more lanes of the window, 3 to 6 times 16 cores on an H100 by our record's numbers, a loss on an RTX 3070 ([run-card](verdicts/05b-ensembles-and-mixed-signal.md#run-card-many-runs-of-one-circuit-as-more-lanes-of-the-cards-window-open), 28 December 2026).
4. Sparse factors and solves of a single circuit stay on the host. They are chains, and one card thread walks a chain 100 to 170x slower than a core.
5. **Every published gain here is against 900 ns evaluations.** The host's kernel is now 76 ns ([PLAN](sources/lead/PLAN.md#step-1-the-three-that-move-everything)). Re-measure before quoting any break-even.
6. Datacenter cards, for evaluation. An FP64-poor card can no longer beat 16 cores at f64 evaluation, though it can win a whole layout, where the solve is over half (measured 2026-12-23; the first argued, [R4-RTX](verdicts/08c-gpu-placement.md#r4-rtx-a-consumer-card-in-the-machine-files-open)).

## What exists, what is measured, what is missing

| Piece | State | Basis |
|---|---|---|
| 31 CUDA entries: the hand-written models, limiting, gather, reduce, dense and sparse factor and solve, `y = A x`, the Newton update | out of the core ([CORE-CUT](verdicts/08c-gpu-placement.md#core-cut-the-first-card-path-out-of-the-core-taken)); their bits equalled the host's scalar run on an L4, two A100 models and an H100, release build | measured in core, [core gpu](../../research/gpu/REPORT.md#2-the-bitwise-oracle-on-cards) |
| Typed launches, columns, card description | in another form: `src/base/exec/queue.zig`, `group.zig` | [core gpu](../../research/gpu/REPORT.md#7-what-remains) |
| Calibration of a card and three card files | out | measured in core, [core gpu](../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s) |
| Planner gates and prices | out; placed all 25 bench cases on the host | measured in core, [core gpu](../../research/gpu/REPORT.md#4-first-card-placement) |
| **A device stage that runs a batch on a card** | a transient's window of steps (TW12); lanes of a sweep **missing** (ES-JG) | [core gpu](../../research/gpu/REPORT.md#4-first-card-placement) |
| **BSIM4, PSP103 or any production model on a card** | BSIM4 and BSIM-CMG without nodes inside, 14 images, bit for bit the library's; no other (TW13) | [core gpu](../../research/gpu/REPORT.md#5-gpu-model-images-item-5) |
| A factor with many threads inside a lane | missing; the built one is one thread per lane | [CORE-LEVEL](verdicts/08b-gpu-factor-and-solve.md#core-level-a-card-refactor-scheduled-by-level-or-by-column-discarded-for-blocks-under-gmres) |
| Card rows for lane batches | never measured; what a sweep would bring back is written down | [ES-JG](verdicts/08c-gpu-placement.md#es-jg-job-gain-and-lane-rows-in-the-calibration-open) |
| AMD | images are built; none has ever run | [r3 hardware](sources/r3/hardware/REPORT.md#42-amd-gpus-through-hip) |

## What to do

Build in this order. Each step ends with a run on a card.

**1. A bench case that should win.** 8,192 lanes of a 26-transistor BSIM4 circuit, as ESpice ran ([r4 gpu2](sources/r4/gpu2/REPORT.md#5-transient-lanes-and-the-bsim4-lane-kernel)). Today no case could show a working card path to be useful.

**2. The resident device stage** ([CORE-45](verdicts/08a-gpu-runtime-and-evaluation.md#core-45-a-card-path-in-the-device-stage-taken-as-a-window-of-steps)).
- Columns: one array per field, lanes of an entry adjacent, `v[entry * W + lane]` ([U1](verdicts/08b-gpu-factor-and-solve.md#u1-lanes-of-one-entry-adjacent-taken)).
- One pass: gather, limit, evaluate, reduce into matrix slots, all queued; one spinning wait. Never block a launch: 31 to 85 us against 7 to 8 (measured on cards, [r4 gpu](sources/r4/gpu/REPORT.md#t1-card-driver-start-launch)).
- Threads: one per (device, lane), never one per lane walking its devices ([ES-G8](verdicts/08a-gpu-runtime-and-evaluation.md#es-g8-one-thread-per-instance-and-lane-taken-the-evaluation-measured-a-lane-batch-not-run)).
- Down over the bus: matrix values and residuals, or only a verdict once factor and solve are on the card. Pinned buffers: 26 and 55 GB/s against 6.7 and 10.9 pageable on an A100 and H100 ([CORE-PIN](verdicts/08c-gpu-placement.md#core-pin-copies-from-pinned-memory-taken-in-loopcu)).
- Start the driver beside the operating point: it takes 152 to 370 ms ([ES-PRE](verdicts/08c-gpu-placement.md#es-pre-driver-start-on-a-thread-beside-the-operating-point-taken-not-timed)).

**3. Production kernels** ([CORE-46](verdicts/08a-gpu-runtime-and-evaluation.md#core-46-production-models-on-a-card-taken-one-model-measured-on-two-cards)). Take the straight-line kernels, not VerA's text: branch-free, no table, 66 divides instead of 143. Embed machine code; from PTX the driver needs 14.5 s for BSIM4 ([r4 gpu2](sources/r4/gpu2/REPORT.md#3-calibration-rows-espice-calibrate---compile-all)). Check registers with `ptxas` first, which needs no card: ESpice's kernel used 255 and spilled ([espice 05](sources/espice/05-levers-gpu.md#g8-lane-kernels-one-thread-per-instance-and-lane)).

**4. Re-calibrate and re-judge** on both new sides, with host rows keyed to the host kernel ([ES-HK](verdicts/08c-gpu-placement.md#es-hk-host-lu-kernel-hash-as-a-key-of-lu-rows-open)).

**5. Only then a card factor**: one launch per level for lanes of a thick matrix ([CORE-LEVEL](verdicts/08b-gpu-factor-and-solve.md#core-level-a-card-refactor-scheduled-by-level-or-by-column-discarded-for-blocks-under-gmres)), and the graph replay of a pass ([ES-GR](verdicts/08a-gpu-runtime-and-evaluation.md#es-gr-cuda-graphs-for-the-launch-chain-taken)).

### Admission rules

| Rule | Number | Basis |
|---|---|---|
| Oracle passed on that card model | every exported entry, bit for bit | the rule stands, [R3-H4](verdicts/08c-gpu-placement.md#r3-h4-oracle-bit-per-backend-and-card-model-taken) |
| Host-only part above CPU time / 1.3: no card | 1.3 margin | the rule stands, [R3-H1](verdicts/08c-gpu-placement.md#r3-h1-host-ceiling-gate-taken) |
| Lane batch of a factor | max(one call, W x F x 18.1 / 8.3 / 58.4 ps) on A100 / H100 / L4 | measured in core, [core gpu](../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s) |
| One circuit's factor to the card | after `1.3 x (table build + start) / (host - card)` refactors | never exercised, [ES-RB](verdicts/08c-gpu-placement.md#es-rb-rent-or-buy-for-the-card-lu-taken) |
| Evaluation, resident data, against 16 cores at 76 ns | from about 7,800 elements a launch on an A100, 4,400 on an H100 | argued: [example](examples/card_batch_break_even.py) on [r4 gpu](sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios) |
| Evaluation, copied both ways, same host | never on an A100; about 20,000 on an H100 | argued, same |
| Right-hand sides before a card solve beats one core | 4 to 16 inverted blocks, 16 to 64 rows | measured on cards, stand-in kernel, [U3](verdicts/08b-gpu-factor-and-solve.md#u3-solve-form-by-right-hand-sides-discarded-no-triangular-solve-is-left-on-a-card) |
| Divide or square root on an FP64-poor card | 8 pipe slots | counted without a card, [R4-DIV](verdicts/08c-gpu-placement.md#r4-div-price-a-divide-as-8-multiplies-on-fp64-poor-cards-taken) |

## What we measured

| Quantity | A100 | H100 | L4 | Source |
|---|---|---|---|---|
| FP64, TFLOP/s; ratio to FP32 | 9.61; 1:2 | 32.4; 1:1.8 | 0.40; 1:49 | [r4 gpu](sources/r4/gpu/REPORT.md#t2-multiply-add-rate-2-flops-per-fma-8-chains-per-thread-1048576-threads) |
| Memory copy; copy inside L2, TB/s | 1.66; 4.1 to 4.6 | 2.96; 6.4 to 7.4 | 0.24; 2.2 | [r4 gpu](sources/r4/gpu/REPORT.md#t3-read-and-copy-rate-against-buffer-size-gbs-of-traffic-copy-counts-read-plus-write-corrected-stride) |
| Launch and spinning wait; each queued launch, us | 7.1; 2.6 | 7.4; 2.1 | 8.0; 3.5 | [r4 gpu](sources/r4/gpu/REPORT.md#t1-card-driver-start-launch) |
| Bus, pinned, GB/s | 26 | 54 | 13 | [r4 gpu](sources/r4/gpu/REPORT.md#t4-host-device-copies-blocking-cudamemcpy-gbs-latency-in-us-for-the-small-sizes) |
| One dependent step of a factor replay, ns (host 0.84 to 1.03) | 136 to 146 | 102 to 110 | 144 to 149 | [r4 gpu](sources/r4/gpu/REPORT.md#t5-one-gpu-thread-as-a-serial-machine-ns-per-dependent-step-card-against-one-core-of-its-own-host) |
| BSIM4-sized stand-in: 1; 65,536; 1,048,576 instances, us | 35; 142; 1,806 | 24; 49; 531 | 94; 2,090; 32,760 | [r4 gpu](sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios) |
| The same with copies, 1,048,576 instances, us | 9,905 | 4,184 | 48,440 | [r4 gpu](sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios) |
| ESpice's BSIM4: 1; 1,024; 16,384 instances, us | 106; 125; 357 | 90; -; 275 | - | [r4 gpu2](sources/r4/gpu2/REPORT.md#3-calibration-rows-espice-calibrate---compile-all) |
| ESpice, 8,192 lanes of 26 devices, against 8 cores | 2.31x | 2.58x | - | [r4 gpu2](sources/r4/gpu2/REPORT.md#5-transient-lanes-and-the-bsim4-lane-kernel) |
| ESpice, one 10,000-transistor circuit without parasitics | 2.62x | 2.70x | - | [r4 gpu2](sources/r4/gpu2/REPORT.md#4-decks-under-cuda-and-cpu-on-the-same-host) |
| ESpice, 10,000 transistors with parasitics, factor on the host; on the card | 1.25x; 1.17x | 1.33x; 1.61x | - | [r4 gpu2](sources/r4/gpu2/REPORT.md#4-decks-under-cuda-and-cpu-on-the-same-host) |
| One right-hand side, inverted blocks, against one core | 0.11 to 0.36x | 0.16 to 0.38x | 0.21 to 0.45x | [r4 gpu](sources/r4/gpu/REPORT.md#t7-triangular-solve-with-a-shared-factor-nonzero-right-hand-side-pairs-per-second-u-solve-unless-noted) |
| Exact INT8 products over native f64, order 1,000 to 4,000 | 0.04 to 0.24x | 0.07 to 0.28x | 1.4 to 4.9x | [r4 gpu](sources/r4/gpu/REPORT.md#t9-dense-matrix-product-gflops-2n3-over-median-time-of-5) |

Three cautions. Each card was rented once or a few times and CPU walls differ by up to 1.45x between hosts ([r4 gpu2](sources/r4/gpu2/REPORT.md#8-not-measured-and-why)). "Stand-in" kernels settle card constants, not ours ([r4 audit](sources/lead/round4-AUDIT.md#2-gpu-from-its-files)). In sweeps, ESpice's gain is over a CPU path that spent most of its time in the 900 ns evaluation.

## Did the discards rest on too few evaluations a launch?

Yes, for single circuits. The bench's refusals say so in words: "no model has enough instances per launch", on 15 of 25 cases. Three things would multiply the batch:

| Source of batch | Elements a launch | What stops it |
|---|---|---|
| Lanes of a sweep or Monte Carlo | lanes x devices: 200,000 for 8,192 x 26 | no runtime path; lane set-up on one thread was a third of ESpice's wall |
| Harmonic-balance samples | samples x devices | no runtime path ([ES-HBS](verdicts/08a-gpu-runtime-and-evaluation.md#es-hbs-harmonic-balance-samples-on-the-card-open)) |
| **A window of W time steps** | W x devices: 64,000 for 1,000 transistors at W = 64 | the forward sweep in time |

**Answered 2026-12-22** ([window 5](sources/r5/window/REPORT.md#5-cards-question-4)): the sweep cannot be cut, so the third row is closed at 1,000 transistors and worth a test only near 10,000 on an H100 (1.4 to 1.8x, modelled). The estimate before the study: At 64,000 resident elements an A100 evaluates 2.7x and an H100 7.8x faster than 16 cores at 76 ns (argued). A window needs more evaluations: 1.3 to 3.3x at W = 32 to 64 on the lead's toy, 4.9 to 5.5x on [ours](examples/card_window_starts.py). The larger obstacle is the sweep, W solves in a row: about 0.86 ms at W = 64 and 1,000 transistors, against 0.39 ms for all evaluations on 16 cores. So a window alone gives a card at most about 1.4x on the round. **It becomes a card case only with a sweep that is parallel in time, or with several circuits at once.** The study is open ([WIN](verdicts/08a-gpu-runtime-and-evaluation.md#win-a-window-of-time-steps-as-the-cards-batch-taken-planned-for-cards-loop-written-never-run-on-one)).

These verdicts move when the batch grows or evaluation gets cheap: [ES-G5](verdicts/08a-gpu-runtime-and-evaluation.md#es-g5-resident-newton-loop-on-the-card-taken-planned-loop-written-never-run-on-a-card) (resident loop), [ES-GR](verdicts/08a-gpu-runtime-and-evaluation.md#es-gr-cuda-graphs-for-the-launch-chain-taken) (graphs) and [CORE-COMPACT](verdicts/08a-gpu-runtime-and-evaluation.md#core-compact-launch-only-the-lanes-and-devices-still-working-taken-above-some-25000-to-50000-devices-a-launch). These do not: [ES-FREQ](verdicts/08a-gpu-runtime-and-evaluation.md#es-freq-frequency-lanes-on-the-card-discarded), [ES-2C](verdicts/08c-gpu-placement.md#es-2c-one-lu-split-over-two-cards-discarded), [R2-SHARE](verdicts/08b-gpu-factor-and-solve.md#r2-share-a-shared-factor-makes-a-card-fp64-bound-discarded).

## Closed, and why

- ParaDiag windows: 319 passes and more once a transistor cuts off ([A8](verdicts/04b-parallel-in-time.md#r1-a8-paradiag-a-window-as-shifted-complex-solves-open-re-judge)).
- "55 to 263 free lanes": arithmetic read as a lane count; bytes bind first ([R3-55](verdicts/08b-gpu-factor-and-solve.md#r3-55-55-to-263-free-lanes-on-one-chain-discarded)).
- A shared factor filling the FP64 pipe: 4% at best ([R2-SHARE](verdicts/08b-gpu-factor-and-solve.md#r2-share-a-shared-factor-makes-a-card-fp64-bound-discarded)).
- f32 conjugate gradients on supply meshes: 10x the work of a factor ([A2](verdicts/07-large-and-post-layout.md#a2-mesh-solve-by-conjugate-gradients-or-multigrid-discarded)).
- Jacobi and approximate-inverse solves: divergence or 10 to 98 iterations ([F3](verdicts/08b-gpu-factor-and-solve.md#f3-chain-free-solves-of-one-block-taken-on-a-card-with-r3-product-counted-not-timed)).
- Frequency lanes: a thin complex factor is one chain a lane, and the host does a frequency in under a microsecond ([ES-FREQ](verdicts/08a-gpu-runtime-and-evaluation.md#es-freq-frequency-lanes-on-the-card-discarded)).
- One factor over two cards ([ES-2C](verdicts/08c-gpu-placement.md#es-2c-one-lu-split-over-two-cards-discarded)); delay lines on a card ([ES-HIST](verdicts/08c-gpu-placement.md#es-hist-waveform-history-lines-stay-on-the-host-discarded)); Apple and Intel client GPUs, no f64 ([R3-APPLE](verdicts/08c-gpu-placement.md#r3-apple-apple-and-intel-gpus-discarded)).
- Lane-major values: 8 to 10x slower on an A100 ([U1](verdicts/08b-gpu-factor-and-solve.md#u1-lanes-of-one-entry-adjacent-taken)).

## Open

- **What one step of a card factor's chain consists of.** 2.0 us on an A100, planned three times, never split ([ES-M0](verdicts/08b-gpu-factor-and-solve.md#es-m0-attribute-one-chain-step-open)).
- Whether straight-line BSIM4 fits a card's registers, and its time ([CORE-46](verdicts/08a-gpu-runtime-and-evaluation.md#core-46-production-models-on-a-card-taken-one-model-measured-on-two-cards)).
- Batched dense factors for harmonic balance: the best-shaped card work in the study, never counted ([ES-G1](verdicts/08c-gpu-placement.md#es-g1-lane-groups-host-work-on-the-pool-then-a-batched-dense-lu-open)).
- A front's inverse refreshed instead of refactored: the only idea that shortens the factor's chain ([F2](verdicts/08b-gpu-factor-and-solve.md#f2-front-refresh-across-newton-passes-discarded)).
- Shared mesh factor with thin cells per lane ([B2](verdicts/07-large-and-post-layout.md#b2-one-mesh-factor-for-all-lanes-thin-cells-per-lane-open-re-judge)); pivot blocks inverted on fronts over 454 wide ([F1](verdicts/08b-gpu-factor-and-solve.md#f1-inverted-supernode-blocks-as-a-solve-form-discarded-for-whole-inverses)).
- Two cards ([R3-H3](verdicts/08c-gpu-placement.md#r3-h3-lane-ranges-across-cards-open)), AMD ([R3-HIP](verdicts/08c-gpu-placement.md#r3-hip-amd-instinct-through-hip-open)), a consumer card with our own tools ([R4-RTX](verdicts/08c-gpu-placement.md#r4-rtx-a-consumer-card-in-the-machine-files-open)).
- Contradiction: round 4's stand-in put one card thread at 13 to 22x a core, ESpice's real BSIM4 at 113x. The later, real one wins, for VerA's branchy code. Which holds for a straight-line kernel is unknown ([r4 gpu2](sources/r4/gpu2/REPORT.md#3-calibration-rows-espice-calibrate---compile-all), [r4 gpu](sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios)).
- Contradiction: batches of 1,000 delay lines won once and lost once ([ES-HIST](verdicts/08c-gpu-placement.md#es-hist-waveform-history-lines-stay-on-the-host-discarded)).

**What vendors claim** (added by the check, 2026-12-22; [r3 literature 1.10](sources/r3/literature/REPORT.md#110-commercial-gpu-spice-what-is-actually-disclosed), vendor statements, no independent benchmark): Synopsys 4 to 12x, Cadence up to 8x against 16 threads, Empyrean 10x against 16 cores, all on **large post-layout** circuits. None claims a gain before layout. Two credit the card's own dense or sparse solver, not evaluation.

## Where it lives in the code

| Module | Holds | State |
|---|---|---|
| `src/base/exec/` | backends, launches, columns, driver description | built |
| `src/device/kernel/root.zig` `exported` | the list of card entries | built, hand-written models only |
| `src/solver/linear/sparse_lu/replay.zig` | `lu_replay`, `lu_replay_solve`, one thread per lane | built; wrong shape for thick matrices |
| `src/session/calibrate/card*` | measured rows | built |
| `src/session/plan/place.zig`, `cost.zig` | gates and prices | built |
| `src/session/run/root.zig` `unbuilt` | the refusal | to be removed by request 45 |
| `tests/gpu_oracle.zig` | bits, and a test per entry | built |

Examples: [break-even and window arithmetic](examples/card_batch_break_even.py), [level-scheduled lane factor](examples/card_lane_factor.c), [inverted blocks](examples/card_solve_inverted_blocks.py), [window starts](examples/card_window_starts.py), [one body as host lanes and PTX](examples/card_entry.zig).

## References

| Source | Supplies | Status |
|---|---|---|
| Wang et al., arXiv:2101.02270 | batched power-flow factors flat to about 2,000 systems | read by r4 hardware2 |
| SABLE, arXiv:2606.07099 | 64x the systems for 4.1x the time on a small grid | read, re-checked by the audit |
| arXiv:2610.27930 | a workstation card matches 32 server cores on large grids | read by r4 hardware2 |
| Liu et al., SC23, [PDF](https://crd.lbl.gov/assets/Uploads/SC23_3DSpTRSV_final.pdf) | triangular solves on A100 | read |
| Chen et al., TPDS 2015, [PDF](https://nics.ee.tsinghua.edu.cn/people/chenxm/papers/tpds15.pdf) | circuit factor on a GPU equals 10 CPU threads; solves stay on the host | read |
| Jia et al., arXiv:1804.06826 | instruction and memory latencies of a card | read |
| Świrydowicz et al., arXiv:2306.14337 | resident solver loops: factor 3.4x, solve slower | read |
| Yamazaki et al., [slides](https://www.osti.gov/servlets/purl/1813285) | supernodal and partitioned-inverse solves | slides read |
| EEspice, arXiv:2604.03079 | colouring against stamping conflicts | read |

Lists with every source opened: [r4 hardware2](sources/r4/hardware2/REPORT.md#sources), [r3 hardware](sources/r3/hardware/REPORT.md#sources), [r4 gpu](sources/r4/gpu/REPORT.md#8-sources).
