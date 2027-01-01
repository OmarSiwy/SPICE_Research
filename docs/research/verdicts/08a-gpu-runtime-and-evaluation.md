# Verdicts: the card's runtime path, evaluation and batches

Topic: [08-gpu](../08-gpu.md). Two costs changed under these ideas after they were judged. The host's BSIM4 evaluation goes from about 900 ns to 76 ns (PLAN 1A, prototype), and a barrier on 16 cores costs 0.9 us (PLAN 1B). Entries say whether the verdict survives that. Figures marked "argued here" are arithmetic on the cited rows, checked by `examples/card_batch_break_even.py`.

### WIN A window of time steps as the card's batch: TAKEN (planned for cards; loop written, never run on one)

**Campaign, 2026-12-22 (batch `card`): reopened and taken for cards.** Its reason, "the sweep cannot be cut", fell: [cg-couple](08b-gpu-factor-and-solve.md#cg-couple-the-window-solved-at-once-krylov-over-all-steps-small-blocks-as-preconditioner-taken-in-the-core). `logic_10k` needs 198 waits at width 32; priced at 23 to 27 ms on an H100 against 7.2 s of ngspice on one EPYC core. Never run on a card.

**Settled 2026-12-22 (check): `closed: argued` for one circuit of 1,000 transistors.** [window 5](../sources/r5/window/REPORT.md#5-cards-question-4), modelled on counted rounds and round 4's stand-in card times: an *infinitely fast* card gives 1.5 to 1.8x over the same window on 16 cores, so the 2x line cannot be met. The sweep is the floor, as argued below, and cannot be cut ([r5w-sweep](04b-parallel-in-time.md#r5w-sweep-shortening-the-sweep-in-time-discarded)). At 200 transistors the card's floor of 27 us alone exceeds the 16 us that 16 cores need. **Reopen** at about 10,000 transistors on an H100 with a straight-line kernel and the sweep overlapped: 1.4 to 1.8x, untested. The window itself moves to the host: [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish). The text below is the state before.


**What it is.** Newton on W consecutive time steps of one circuit at once. A round evaluates N devices at W steps (independent), assembles and factors W matrices of one pattern (independent), then one forward sweep in time couples them exactly: `J_n dx_n = -F_n + (C/h) dx_(n-1)`, one triangular solve a step. Steps that pass SPICE's test leave at the front; new ones join at the back. For a card the point is the batch: W x N evaluations a launch out of a single circuit.

**Reasoning.** Every card discard for a single circuit rests on batch size: 1,000 transistors are 1,000 elements, and a card's kernel time is flat up to about 4,096 (T8). A window removes that reason. With data kept on the card and the stand-in kernel, 65,536 evaluations take 142 us on an A100 and 49 us on an H100, against 393 us on 16 cores at 76 ns and 80% efficiency: 2.8x and 7.9x (argued here). At 1,000 transistors one pass breaks even near W = 8 on an A100 and W = 5 on an H100. The lead's toy needs 1.1 to 1.4x the evaluations at W = 16 and 1.3 to 3.3x at W = 32 to 64, so on that toy most of the H100's gain survives and little of the A100's.

**The sweep is what may kill it.** It is W dependent solves. At 2.7 us a solve for 200 transistors, and about 13 us for 1,000 if it scales with size, a window of 64 spends about 0.86 ms in the sweep, more than the 0.39 ms its evaluations take on 16 cores. A card that made evaluation free would then speed the round up by about 1.4x (argued here). On a card the sweep is worse: the core's solve is one thread per lane, and one dependent step costs about 100 ns there. So the window needs either a sweep that is parallel in time (cyclic reduction, or a scan on the few unknowns that carry state) or many circuits at once.

**What it assumed.** The toy has smooth transistors, fixed steps, no limiting and no breakpoints. A second toy (square-law inverters under a sine) needs 2.2 to 2.8x the evaluations at W = 16 and 4.9 to 5.5x at W = 64, for 5.6 to 7.2x and 11 to 13x fewer rounds. At those counts the A100 loses and the H100 keeps 1.2 to 1.6x. It also diverges at steps of 5 ps when far steps start on an extrapolated line, and converges when they start flat: the start rule matters.

**Lesson.** No round tested this for nonlinear circuits. They closed parareal, ParaDiag with an averaged Jacobian, and waveform relaxation, and read that as "time is sequential". All three replace the exact coupling by an approximation; the exact sweep was never priced.

**Next.** The study `r5/window` runs now (host first). For the card: (1) count evaluations and rounds at W = 16 and 64 on the busy set with real BSIM4; (2) price a time-parallel sweep in multiply-adds. Kill line: under 2x over 16 cores at 1,000 busy transistors on an H100.

**Evidence.** [round 2: A8. ParaDiag transient: **verdict changed for H2](../sources/lead/RESEARCH-challengers-v2.md#a8-paradiag-transient-verdict-changed-for-h2-a-conditional-win-still-loses-on-h0-and-h1-superseded-by-b6), [round 2: B6. Time lanes on a chain-bound factor (supersed](../sources/lead/RESEARCH-challengers-v2.md#b6-time-lanes-on-a-chain-bound-factor-supersedes-a8-h2-only), [r4 gpu: T8. Device-evaluation stand-in (24 stages; see t](../sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything); toy: `/home/claude/work/r5/window/window.log`, [window_newton.py](../examples/window_newton.py), [card_window_starts.py](../examples/card_window_starts.py)

### CORE-45 A card path in the device stage: TAKEN (as a window of steps)

**2026-12-24.** Done in another form: what runs on a card is a transient's window of steps, whole, so nothing of a batch comes down between two iterations (docs/DECISIONS.md TW12). A sweep's lanes on a card stay open (ES-JG).

**2026-12-22, campaign, both paths.** OPEN until run A. The stage that this asks for is written as a program of its own, loop.cu: nothing returns to the host but a few words a wait, and on a processor it takes every step of the testbed. That residency is needed is now also priced: evaluation alone is 16 to 18% of the loop, so a card that only evaluated could save no more than that of its own loop. The host's half stands as it is: the CPU has its stage. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** The path that lets a plan with work on a card execute: a batch's columns go up once, one launch per kernel, the staged outputs or the reduced planes come down, and the answers equal the host's.

**Reasoning.** Everything around it exists: 31 entries proven bitwise on four card models, typed launches, calibrated files, a planner with card gates. The spine still refuses any plan that names a card (`run.unbuilt` returns `not_built`), so no bench case has ever run on one. The calibration shows the shape of the win for the cheap hand-written models: 27 to 261x one core a pass at a million instances, kernels only.

**What it assumed.** Judged on hand-written models of 2 to 76 ns an instance, where the break-even is 617 to 746 instances. With real models at 76 ns the break-even is lower against one core and much higher against 16 (see CORE-46).

**Residency is the requirement, not an optimisation.** With copies both ways the stand-in's round trip is 9.4 ns an instance on an A100 at any size, which is slower than 16 cores at about 6 ns. So a path that only offloads evaluation can never win on an A100 against the new host, and wins on an H100 only from about 20,000 instances a launch (argued here). Build evaluate, reduce and combine on the card from the start.

**Lesson.** It was built up to the last step and then dropped: the plan written after round 5 had no card row until the audit of 2026-12-22 put it back. A capability with no run on the bench is invisible to a plan made from the bench.

**Next.** One session runs `prelayout_single_large` on an L4 with `rt`, `cnl` and `sql` devices, bytes equal to the host's. Then the same with a lane batch.

**Evidence.** [core gpu: 4. First card placement](../../../research/gpu/REPORT.md#4-first-card-placement), [core gpu: 7. What remains](../../../research/gpu/REPORT.md#7-what-remains), [PLAN: Step 5. Close the gaps to the original architect](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan), [r4 gpu: T8. Device-evaluation stand-in (24 stages; see t](../sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios)

### card-auto Card or processor, by the time told: TAKEN

**2026-12-30.** The owner: by default, by the hardware there, and the user told how long. Six prices are read off the card once; two of them are shares of what the host is told for the same work, for its rows know every model and its price of a held solve knows entries and unknowns. A price an entry, the first form, spread five times over eighteen circuits; the share spreads 0.13 to 0.21 on fourteen of them. The line of 0.8 was given, and the runs bear it out: at 0.9 one circuit of 62 would have cost 6.8 times. Every wrong choice kept the processor. A circuit on a resistive rail takes a card 7 to 12 times the processor's time, and not by more directions, as first written: one thread walks the matrix's longest row. At 8 us a round for each entry beyond 32 it is told so (7.15 for 7.0, 12.07 for 11.7). The row comes on top of the rest of the solve: taken as the longer of the two it let one of seven rails through at 1.07; on eight more, named before their runs, none took the card wrongly. A PLL at coarse steps still takes ten times the processor's time and is told 1.04: its window gets 1.7 steps a round (DECISIONS CH1; `research/campaign/card/choice/KILL.md`).

### card-guard A chosen card left again by count: TAKEN

**2026-12-30.** Counts and no clock, or a deck would change its bytes from run to run. Steps a round alone do not tell: the PLL has 2.5 and so has the FinFET layout, which gains, for its steps take 3.5 iterations on the processor as well. Told again for both sides they part: the layouts 0.65 to 0.93, the PLL 2.3, `crowd` 5.5, a rail 8. What is behind a run counts for the card, for the processor begins from nothing (DECISIONS CH1; `research/campaign/card/guard/KILL.md`).

### card-go-on The processor goes on from a card's last published point: OPEN

**2026-12-30.** Priced in a line and not built: `Batch.start` begins at rest from one point, and would need the last three points' unknowns and charges, the clock's state with step and order, the replay's and the limiters' states, and the waveform so far, which the host holds already. Some 100 lines by estimate for 0.4 to 1.2 s at a first look; it pays where a circuit turns hard late, and none has been met.

### card-long-row A long row of the matrix cut over a card's threads: OPEN

**2026-12-30.** One thread walks a row, a wait for memory an entry, while the others are done: 5 to 9 us an entry a round on fifteen circuits. Cut into pieces of 32 the row would cost next to nothing, and what is left is the bound: the processor still wins on logic and chains behind a resistor (1.3 and 1.8 for 7.0 and 11.7), the card on a layout whose wells share a node (0.85 for 3.4). Nobody builds it now.

### CORE-46 Production models on a card: TAKEN (one model measured on two cards)

**2026-12-30.** In, for FinFETs: 14 kernels have an image, four of BSIM4 and ten of BSIM-CMG, in a build that has it. A word in `build/shapes.zig` was not enough, as the entry below says: the card bounded a step by BSIM4's own rule. On an RTX 3070 0.78 of four cores' time on a layout, 1.9 to 3.5 times on chains, whose transistors mostly sleep on the host (DECISIONS TW13).

**2026-12-24.** One kernel has an image in the core, the bench's BSIM4 (`on_card` in `build/shapes.zig`), with limiter and carry in the same launch, 1.31 ns a transistor on an H100 at width 12. Others are a word each in that file; none was tried.

**2026-12-22, campaign, both paths.** Its kill line, over 3 ns an instance at 65,536 on an A100, is passed: 73.6 us with launch and wait, 1.12 ns, and 0 of 76,000 values differ from the host's build (measured, one container a card). Kernels for the CPU are what VerA's fork builds. Left: limiting, gather and sums on a card are written in loop.cu and have run on a processor only (run A). The kernel fills 255 registers and spills 504 to 528 bytes a thread, so R4-K4's census has something to watch.

**What it is.** An evaluation entry per production model compiled for `nvptx64`, an oracle test each, and machine code for each card architecture embedded beside the PTX.

**Reasoning.** VerA's generated BSIM4 on a card (in ESpice) needs 106 us for one instance and 357 us for 16,384 on an A100. Against 0.9 us on one core it repaid from 141 instances (PSP103: 97).

Against 76 ns that same kernel repays from about 1,800 instances on one core and never against 16 cores, because its slope of 15 ns an instance is above their 6 ns (argued here). So the entry must come from the straight-line kernels (R5-K1), not from VerA's text. Those are also the better card code: no branch, no table, 66 divides in place of 143 (each costs 8 slots of the FP64 pipe). About 2,600 pipe slots an evaluation put the arithmetic floor near 0.5 ns on an A100 and 0.15 ns on an H100 (argued here from operation counts).

**What it assumed.** Request 46 was filed when the only source was VerA's library entry, and it assumed an hour of build time for four models and three architectures.

**Lesson.** A break-even is a ratio, and its host side moved 12x in one round. Every quoted "30 to 70", "141" and "800 against 8 lanes" is dated.

**Next.** Emit R5-K1 for `sm_80` (the example shows the route: PTX without a card, `ptxas` counts 30 registers for a small body), run the oracle, then time 1 to 1,048,576 instances. Kill line: over 3 ns an instance at 65,536 on an A100.

**Evidence.** [r4 gpu2: 3. Calibration rows (`espice calibrate --compile](../sources/r4/gpu2/REPORT.md#3-calibration-rows-espice-calibrate---compile-all), [core gpu: 5. GPU model images (item 5)](../../../research/gpu/REPORT.md#5-gpu-model-images-item-5), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r4 hardware2: 0. Bottom line](../sources/r4/hardware2/REPORT.md#0-bottom-line); [card_entry.zig](../examples/card_entry.zig)

**Added 2026-12-22 (check).** Budget the build. Compiling every device kernel of ESpice for a card took 41 minutes, some `ptxas` runs holding 10 to 11 GB each ([13, State of the checks](../sources/espice/13-implementation.md#state-of-the-checks)). A kernel per model and card shape multiplies that; build only the shapes a circuit uses, one at a time.

**2026-12-23, on an RTX 3070.** The straight-line kernel of the bench's BSIM4 is an image of the build, from the source the model library is compiled from, limiter and carry included, bit for bit the library's (`tests/card_oracle.zig`). 17 ns an evaluation there, bound by double precision at 1/64.

### ES-G8 One thread per instance and lane: TAKEN (the evaluation measured; a lane batch not run)

**2026-12-22, campaign, both paths.** Taken, and the gain it argued is measured for the evaluation: with a thread for each transistor and lane, 16,384 take 26.8 us and 65,536 take 45.9 on an H100 (32.8 and 73.6 on an A100), launch and wait included, where a thread for each lane needed 2,490 us for 24,480. The loop for a card launches this way; stamps are pulled by lists, so no colours are needed. On a CPU the same choice, transistors and not circuits in a vector, is r5s-D2. A lane batch through a whole loop is run B.

**What it is.** Launch one thread per (instance, lane). ESpice's lane kernel gives each lane one thread that walks its 24 transistors in turn.

**Reasoning.** Measured: 2.49 ms a tick at 1,020 lanes and 4.4 ms at 8,192 on an A100, against about 0.1 ms for a single instance. The thread's chain is the cost, not arithmetic. Spreading instances needs colours or staged stamps; the core already stages stamps and reduces them in order, so its kernels have this shape.

**What it assumed.** The gain (2.5 toward 0.1 ms) is argued from the single-instance time.

**Next.** Falls out of CORE-45. Check that a lane batch launches lanes x instances elements, and compare with ESpice's 3.2 to 4.4 ms tick.

**Evidence.** [r4 gpu2: 5. Transient lanes and the BSIM4 lane kernel](../sources/r4/gpu2/REPORT.md#5-transient-lanes-and-the-bsim4-lane-kernel), [r4 gpu2: 7. What this changes](../sources/r4/gpu2/REPORT.md#7-what-this-changes), [espice 05: G8 Lane kernels: one thread per instance and lan](../sources/espice/05-levers-gpu.md#g8-lane-kernels-one-thread-per-instance-and-lane)

### ES-G5 Resident Newton loop on the card: TAKEN (planned; loop written, never run on a card)

**Campaign, 2026-12-22 (batch `card`): the loop is written.** `research/campaign/card/kernel/loop.cu` keeps the whole time loop on the card: the host keeps the clock and reads a few numbers a step. It hangs on [cg-couple](08b-gpu-factor-and-solve.md#cg-couple-the-window-solved-at-once-krylov-over-all-steps-small-blocks-as-preconditioner-taken-in-the-core). Never run on a card.

**What it is.** Keep the whole Newton loop on the card: evaluate, reduce, factor, solve, update, limit, test; read one verdict word a pass.

**Reasoning.** Closed because moving the remaining bytes saved under 0.3% of an iteration while the host's LU took tens of milliseconds, and because without a card LU "a resident loop has nothing to be resident around".

**What it assumed.** **The reason no longer holds.** With 76 ns evaluations the bus alone costs more than 16 cores spend evaluating (CORE-45), so residency is the condition for any single-circuit win. The host share it was waiting for (30%) is passed as soon as evaluation is cheap.

**Lesson.** The measurement was right and the reading too wide: it priced residency against the bottleneck of that day.

**Next.** Decide after CORE-45. Count launches a pass (7 to 10 at 2 to 3.5 us queued) against the host's pass, 3 to 4 us on small circuits. Under about 10,000 elements a pass the loop cannot win.

**Evidence.** [espice 05: G5 A resident Newton loop where the host is the](../sources/espice/05-levers-gpu.md#g5-a-resident-newton-loop-where-the-host-is-the-bound), [r4 gpu: T1. Card, driver, start, launch](../sources/r4/gpu/REPORT.md#t1-card-driver-start-launch)

**2026-12-23, run on an RTX 3070.** The loop runs, but the host keeps the decisions: one wait an application and two a round. [cg-couple](08b-gpu-factor-and-solve.md) has the times.

### ES-GR CUDA graphs for the launch chain: TAKEN

**2026-12-24.** In the core (`exec.Queue.replay`). On an H100 a launch costs 2.03 us queued and 0.93 in a graph of 140, 1.71 and 0.01 of it the host's.

**2026-12-22, campaign, both paths.** Waits for run C of PRIORITY.md. The old closing was right for its day and is wrong now. It divided by a factor of 6 to 17 ms a call. The card's loop has no such call: 23 rounds of 27 launches and 175 applications of 7 are 6.1 ms of enqueueing at the measured 3.33 us, 29% of the 21.5 ms priced on an H100, if no kernel outlasts the queue behind it; where kernels are longer than that, less. Fusing kernels by hand attacks the same time and needs no graph: with the kept polynomial (r3-product) enqueueing falls to 4.7 ms by itself. Run C times ten small kernels queued, as one graph, and as one kernel. Kill line, set here: under 5% of the loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**Settled 2026-12-22 (check): `closed: measured`.** Launch graphs: ESpice removed them, since enqueueing took under 0.5% of a 6 to 17 ms call. Reopens when a launch chain has kernels of 100 us to 2 ms, which small batches on a card would.

**What it is.** Record a pass's launches once as a CUDA graph and replay it with one call.

**Reasoning.** Closed at under 0.5% of a call, measured against LU calls of 9 to 15 ms.

**What it assumed.** Each queued launch costs 2.1 to 3.5 us. A pass of 10 launches spends 20 to 35 us on the queue. Beside a 50 to 140 us evaluation of a window or a lane batch that is 15 to 60%.

**Next.** After CORE-45: time one pass with and without a graph. Kill line: under 5%.

**Evidence.** [brief: 2.2 ESpice (https://github.com/Scouren/ESpice)](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice), [r4 gpu: T1. Card, driver, start, launch](../sources/r4/gpu/REPORT.md#t1-card-driver-start-launch)

**2026-12-23, RTX 3070, measured: taken in the window's loop.** Inside a graph a launch costs 0.94 to 0.99 us, queued alone 2.2. One graph an application, one for a round's start and one for its end, recorded again when the inverses in use change (14 times on `digital_pll_use`). With only the inverses in use launched and the points written down meanwhile, 980 to 890 ms. What a graph's launch costs on an H100 is still open: `graph.cu` in the paid run.

### ES-RED Pull reduce in tape order on the card: TAKEN

**What it is.** Devices write their outputs to staging cells; each matrix slot then sums its own cells in a fixed order, one thread a slot.

**Reasoning.** Adding into the matrix from many threads needs atomics, whose order changes from run to run; ESpice saw Newton stop converging with them. The pull form is deterministic and equal to the host bit for bit on four card models. Counted at 0.044 ns a slot on an A100, bound by memory.

**Next.** Settled. With R5-K1's 24 outputs the staging shrinks about sixfold, which helps a card more than the host.

**Evidence.** [core gpu: 2. The bitwise oracle on cards](../../../research/gpu/REPORT.md#2-the-bitwise-oracle-on-cards), [r4 hardware2: 2. Studying GPU behaviour without a card](../sources/r4/hardware2/REPORT.md#2-studying-gpu-behaviour-without-a-card), [round 1: A13. Pull-style assembly from a contribution map](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map); code `kernel/reduce.zig`

### ES-CB Colour the instances to stamp without atomics: DISCARDED

**Campaign, 2026-12-22 (batch `card`): bounded on a card.** Pulling every device output into nodes and entries moves 1.05 GB in the whole loop of `logic_10k` (counted from the written loop), 0.36 ms of its 23 on an H100 at the measured copy rate: 1.6%. Ten colours would add more than that in launches alone (25 rounds x 10 x 3.33 us = 0.8 ms). [bytes](../../../research/campaign/card/bytes.txt)

**What it is.** Colour the instances so that no two of a colour touch one matrix cell, and launch a colour at a time.

**Reasoning.** It avoids atomics but costs a launch per colour. Published on a CPU: 4.4x at 26 colours and under 1x at 334, where supply nodes touch everything. The staged reduce has no such limit and is built.

**What it assumed.** Holds under today's costs; a launch has not become cheaper.

**Next.** Only if staging memory ever binds on a card.

**Evidence.** [espice 05: G8 Lane kernels: one thread per instance and lan](../sources/espice/05-levers-gpu.md#g8-lane-kernels-one-thread-per-instance-and-lane), [r4 hardware2: 3.1 Published scaling](../sources/r4/hardware2/REPORT.md#31-published-scaling)

### ES-FBYP Bypass mask in the card's evaluation kernel: DISCARDED (for the packed list)

**What it is.** The card's form of skipping a device whose inputs did not move: a mask, or better a compacted list of live devices.

**Reasoning.** No report built it. A mask saves arithmetic but not launches or threads.

**What it assumed.** Replay (PLAN 1C) leaves few devices a pass on quiet circuits. That destroys a card's batch unless a window or lanes multiply it.

**Next.** See CORE-COMPACT.

**Evidence.** [espice 16: 3. Levers of this branch](../sources/espice/16-gpu-parity.md#3-levers-of-this-branch), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)

**2026-12-22, campaign.** A mask leaves the launch its full width, and the kernel's time is set by its width. The packed list, CORE-COMPACT, is the form that can save. On the host the mask is D-RM2's whole blocks in place: 1.0 to 1.5 times the packed blocks with r5t-R1. [report](../../../research/campaign/evaluations/REPORT.md), `card.py`.

### CORE-COMPACT Launch only the lanes and devices still working: TAKEN (above some 25,000 to 50,000 devices a launch)

**What it is.** Before each launch, gather the indices of the devices and lanes that still need work and launch only those.

**Reasoning.** Kernel time is flat to about 4,096 elements, so compaction pays only above that. It belongs to lane batches, where lanes converge at different passes, and to windows, where steps retire.

**Next.** Count live elements a pass on `ensemble_op` and on the window study's busy cases. Kill line: live share above 70% on average.

**Evidence.** [r4 gpu: T8. Device-evaluation stand-in (24 stages; see t](../sources/r4/gpu/REPORT.md#t8-device-evaluation-stand-in-24-stages-see-text-microseconds-per-call-and-ratios), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)

**2026-12-22, campaign.** Priced with the counts of real runs and the H100 rows. Packing costs two more queued launches (4.2 us) and a pass over the devices. One step of 10,000 devices: all 21.1, 12.2 and 9.6 ms a run, packed 23.0, 13.5 and 10.5: **a loss**, since the kernel is flat to some 16,000. A window of 8: 5.4, 3.7 and 2.5 against 3.5, 3.5 and 2.2. It pays from 23,000 devices a launch when 0.3% are awake, 29,000 at half, 52,000 at 71%. Its kill line, a live share over 70% on average, is met by `sram_10k` with r5t-R1 (69.5 to 71%) and by nothing else. [report](../../../research/campaign/evaluations/REPORT.md), `card.py`.

### R4-RES Residual pass over instances x lanes: DISCARDED (with r2-B4)

**2026-12-22, campaign, both paths.** Closed with r2-B4, which failed its line as a default (level ratios 0.49 to 1.35 against 0.25, counted). By itself it is a price: 61 of 78 ns on a CPU, at most 3 to 4% of the loop on a card (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** In ensembles, the kernel that fills a card is the values-only pass over instances x lanes, not the solve.

**Reasoning.** Round 3 re-priced B4 and found its absolute time 2.4x optimistic because this pass was priced at the pipe. Values cost 0.56 to 0.62 of a full evaluation in VerA, and 61 of 78 ns in the straight-line kernel, so the saving is smaller than any round assumed.

**Next.** Price B4 on a card with 61/78 instead of 0.37.

**Evidence.** [r3 hardware: 1.10 The model numbers behind B2, B4 and B6](../sources/r3/hardware/REPORT.md#110-the-model-numbers-behind-b2-b4-and-b6), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### A11 Lane-parallel envelope: pointer to r1-A11

**Settled 2026-12-22.** One idea, one verdict: [r1-A11](05a-small-signal-periodic-envelope.md#r1-a11-all-slow-points-of-an-envelope-at-once-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; argued; best number 3 to 5x at 64 slow points on a datacenter card (argued).

**What it is.** Envelope analysis with all P points of the slow axis solved at once, each point one lane that integrates one fast period.

**Reasoning.** P periods of N devices are the batch a card needs, and evaluation dominates. Argued at 3 to 5x for P = 64 and about 1x for 16.

**What it assumed.** The estimate used the old lane kernel at 120x a core.

**Next.** Count one-period integrations against a march on the AM carrier case. Kill line: 3x the march's.

**Evidence.** [round 1: A11. Lane-parallel envelope: all-at-once colloca](../sources/lead/RESEARCH-challengers.md#a11-lane-parallel-envelope-all-at-once-collocation-on-the-slow-axis), [round 2: The rest, briefly](../sources/lead/RESEARCH-challengers-v2.md#the-rest-briefly)

### R4-NOBLOCK Never block per launch: TAKEN

**What it is.** Queue launches and spin once a pass; never block.

**Reasoning.** A blocking wait costs 31 to 85 us against 7 to 8 for a spinning one.

**Next.** Settled.

**Evidence.** [r4 gpu: T1. Card, driver, start, launch](../sources/r4/gpu/REPORT.md#t1-card-driver-start-launch)

### R4-NODIV Lane index from a grid dimension: TAKEN

**What it is.** Take the lane index from the launch grid or a shift, never from integer division.

**Reasoning.** Dividing by a run-time lane count made the counted refactor kernel 151 instructions for 2 of arithmetic.

**Next.** Check each new lane kernel's PTX for `div.u64` and `rem.u64`; the build census (R4-K4) can do it.

**Evidence.** [r4 hardware2: 0. Bottom line](../sources/r4/hardware2/REPORT.md#0-bottom-line), [r4 for-gpu: 2. Entry points and argument layouts](../sources/r4/hardware2/FOR_GPU.md#2-entry-points-and-argument-layouts)

### R3-T1 One by-value argument block per kernel: OPEN

**2026-12-22, campaign, both paths.** Answered by run 1 of PRIORITY.md whatever its times say: if loop.cu starts, a by-value block of this size works. No cost either way.

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

**What it is.** Pass a kernel one by-value struct of addresses, a count and parameters, instead of 25 separate arguments.

**Reasoning.** The PTX has the same instructions. A 200-byte by-value argument was never launched through Gompute. The core built explicit parameters instead, checked at compile time.

**Next.** Launch `raw_mos_block` once on any card, together with CORE-45. It matters for kernels with more than about 30 columns, which R5-K1 has.

**Evidence.** [r3 toolchain: 2c. Device-evaluation-shaped kernel: 8 input and](../sources/r3/toolchain/REPORT.md#2c-device-evaluation-shaped-kernel-8-input-and-12-output-buffers), [r3 toolchain: 7. Candidates](../sources/r3/toolchain/REPORT.md#7-candidates)

### R4-CTR Hardware counters and kernel traces on a card: OPEN

**2026-12-22, campaign, both paths.** On the CPU: no cost: a processor's counters are read already. On a card: open, run F: a container may not read a card's counters; it would settle the scattered reads that are priced with least trust. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Read hardware counters (`ncu`, CUPTI) for bytes, cache hits and pipe use a kernel.

**Reasoning.** Every "what binds" statement on a card is inferred from rates. Containers without privileges cannot read the counters.

**Next.** Once, on a plain VM or the owner's laptop, for `lu_replay` and the evaluation entry.

**Evidence.** [r4 gpu2: 8. Not measured, and why](../sources/r4/gpu2/REPORT.md#8-not-measured-and-why), [r3 hardware: 3. GPU measurement plan (ten measurements)](../sources/r3/hardware/REPORT.md#3-gpu-measurement-plan-ten-measurements)

### ES-HBS Harmonic-balance samples on the card: OPEN

**2026-12-22, campaign, both paths.** On the CPU: about 5 ns a transistor on 16 cores. On a card: open, run B's kernel answers most of it: 0.44 ns a transistor on an H100 and 0.75 on an A100 (measured); the dense factor (ES-G1) is the larger part.

**What it is.** Evaluate every time sample of a harmonic-balance period as one lane.

**Reasoning.** Samples are independent evaluations of one circuit, which is a natural batch: samples x devices. ESpice wrote the lift (66 of 86 models qualify) and never ran it. Its other harmonic-balance lanes lost because the host did the dense factors (6.3 s against 23.3).

**What it assumed.** That loss was host work on one thread, not the card.

**Next.** With CORE-45: `balance` at 64 to 1,024 samples of 100 or more devices.

**Evidence.** [espice 16: State](../sources/espice/16-gpu-parity.md#state), [espice 05: Where the GPU wall goes](../sources/espice/05-levers-gpu.md#where-the-gpu-wall-goes)

### ES-FREQ Frequency lanes on the card: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: won there: frequencies as lanes of a processor's vector are the host's own path for AC and noise.

**What it is.** One lane a frequency for AC, noise and S-parameters on the card.

**Reasoning.** 99% of the wall was host work, so the card path ran at 0.30x.

**What it assumed.** Holds more strongly now. The host's lane driver targets 0.83 us a frequency on one core (PLAN step 4), and a thin complex factor on a card is one chain per lane.

**Next.** Only for thick matrices with thousands of frequencies, after CORE-LEVEL.

**Evidence.** [espice 05: Where the GPU wall goes](../sources/espice/05-levers-gpu.md#where-the-gpu-wall-goes), [PLAN: Step 4. The linear solver](../sources/lead/PLAN.md#step-4-the-linear-solver)

### ES-SSCARD Small-signal analyses on the card: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: won there: small solves price to the host. On a card: closed, priced: these analyses are one factor and a few solves with it, and one right side on a card is 2.2 to 8.9 times slower than on one core even in the best form (measured, F1). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Transfer function, sensitivity and pole-zero through the card's factor.

**Reasoning.** Never started; listed only for completeness of the card path. Small solves price to the host.

**Next.** None until a card factor wins somewhere.

**Evidence.** [espice 16: 2. Analyses on the card today](../sources/espice/16-gpu-parity.md#2-analyses-on-the-card-today)

### ES-DV Voltage clamp in the card's update kernel: TAKEN

**2026-12-30.** In, on the host's window and the card's by one rule, and only where a device has no limiter: half of the sources' range an iteration (DECISIONS TW13).

**2026-12-22, campaign.** The same rule as [ES-DVOPT](09b-host-levers-in-these-notes.md#es-dvopt-bound-on-the-newton-update-dv-taken), which was measured: 5.7x fewer iterations, each a dependent round on a card, and the clamp needs nothing but the node's own update. No card has run the kernel. [report](../../../research/campaign/iterations/REPORT.md).

**What it is.** The voltage clamp `dv` inside the lane update kernel.

**Reasoning.** Written in ESpice and bitwise on the host form; no card ran it. The core has no `dv` at all (see ES-DVOPT).

**Evidence.** [espice 16: State](../sources/espice/16-gpu-parity.md#state)

### ES-LADDER Continuation ladder on lanes: OPEN

**2026-12-22, campaign.** Not run on a card; counted for how often a lane would need it. With the clamp ([ES-DVOPT](09b-host-levers-in-these-notes.md#es-dvopt-bound-on-the-newton-update-dv-taken)) none of 17 PSP103 and ten diode circuits leaves plain Newton, nor do 160 samples at 5% mismatch (nor at 50%). Only points past a fold do. So the state machine a lane is not worth building first: send the failed lane to the host, whose ladder is there anyway, and keep device gmin for sweeps across a fold. [report](../../../research/campaign/iterations/REPORT.md).

**What it is.** gmin and source stepping as a state machine a lane: the host decides each lane's rung, the card runs every lane's Newton.

**Reasoning.** Written, unbuilt. Without it, sweeps of hard operating points fall back to the host.

**Next.** After CORE-45, as part of `ensemble_op`.

**Evidence.** [espice 16: State](../sources/espice/16-gpu-parity.md#state)

### ES-UIC Start values and hold rows on lanes: OPEN

**2026-12-22, campaign, both paths.** A feature, plan step 5 (GPU path). For one circuit the start is made on the host, so nothing is missing. A lane batch that starts on a card needs hold rows in its Newton: one conductance and one current a held node.

**2026-12-22, campaign.** Not testable here: it is rows of the lane Newton, which runs only on a card. The rule itself was exercised on the host (a node held by a 1e10 row in the first solve, released after it) by the latch circuits of the operating-point harness: 5 iterations, the chosen state every time. [report](../../../research/campaign/iterations/REPORT.md).

**What it is.** Start values, nodesets and hold rows in the lane Newton.

**Reasoning.** Written, unbuilt; 46 corpus decks need it. In the core these are rows of the technique, so the card reduce may carry them for free.

**Next.** Check when CORE-45 lands.

**Evidence.** [espice 16: State](../sources/espice/16-gpu-parity.md#state)

### ES-XSTATE Order 3 to 6 Gear, snapshots and coupled inductors on lanes: OPEN

**2026-12-22, campaign, both paths.** A feature, plan step 5 (GPU path, lane batches). The core must offer: history planes for orders 3 to 6 and coupled inductors in the lanes' companion rows.

**What it is.** Gear orders 3 to 6, state snapshots and the coupled-inductor charge fix on lanes.

**Reasoning.** Written and bitwise on the host form. One to three decks each.

**Next.** Low value; keep the list for the parity inventory.

**1 January 2027.** Orders 3 to 6 are closed: ngspice raises the order from 1 to 2 and never on, and ESpice runs `maxord` 3 to 6 at 2, so no deck has an answer of such an order (DECISIONS SC26). Snapshots and coils on lanes stay as they were.

**Evidence.** [espice 16: State](../sources/espice/16-gpu-parity.md#state)

### ES-DLINE Delay-line history as a ring per instance on the card: OPEN

**2026-12-22, campaign, both paths.** A feature, now in step 5's list. The contract must offer: a per-instance ring of past values with its length set at start, read by interpolation. 20 of 86 models are refused for lack of it. As a speed idea it is dead: es-ltra needs no history.

**What it is.** A ring buffer an instance on the card for delay lines and Laplace sources.

**Reasoning.** 20 of 86 models are refused for lack of a state kernel from the model compiler.

**Next.** Only with a deck of thousands of lines; see ES-HIST for the opposite evidence.

**Evidence.** [espice 16: What the census sizes (rows 8 and 12)](../sources/espice/16-gpu-parity.md#what-the-census-sizes-rows-8-and-12)

### ES-EMIR Current-density reduce on the card: OPEN

**2026-12-22, campaign, both paths.** A feature, now in step 5's list. The core must offer: per-device terminal currents at accepted points to a listener, which mem-wave's record gives for saved unknowns only.

**What it is.** Current-density checks by one reduce over the device planes on the card.

**Reasoning.** Listed at about 200 lines; no evidence and no user yet.

**Evidence.** [espice 16: 1. Refusals, most valuable first](../sources/espice/16-gpu-parity.md#1-refusals-most-valuable-first)

### ES-LCONF One confirm per factor inside the lane kernels: DISCARDED (ES-C3 on a processor; no loop to confirm on a card)

**2026-12-22, campaign, both paths.** Decided by ES-C3, which was waited for: on a processor the second solve of a step goes away with equal bits. In a lane batch the rule is the same line of the time loop. On a card there is no confirming factor to skip: a device-free run is one round of independent solves.

**What it is.** Skip the confirming factor for linear circuits inside lane kernels.

**Reasoning.** The host form measured no gain (ES-C3); no reason to expect one here.

**Evidence.** [espice 16: 3. Levers of this branch](../sources/espice/16-gpu-parity.md#3-levers-of-this-branch)

### ES-ACOMB The reduce forms A = G + alpha C on the card: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, measured: inside the noise at 900 ns an evaluation, and the host's sums already write A in one pass where a window does not need C apart. On a card: closed, priced: a window needs C by itself to couple its steps, so both planes are read anyway; writing A as well would save 4 us of a round's 937 on an H100, 0.5%. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** The card's reduce writes `A = G + alpha C` directly.

**Reasoning.** On the host it was inside the noise when evaluation cost 900 ns. On a card it removes a whole pass over two planes, and bytes bind there.

**Next.** Decide with CORE-45's first profile.

**Evidence.** [espice 16: 3. Levers of this branch](../sources/espice/16-gpu-parity.md#3-levers-of-this-branch), [espice 13: Wave 3 censuses](../sources/espice/13-implementation.md#wave-3-censuses)

### card-asleep Only the transistors awake are evaluated on a card: DISCARDED

**2026-12-25.** On the CPU: taken long ago (bypass by budget). On a card: counted, no kernel written.

- **What it is.** A test of each transistor's terminals against where it was last evaluated; the awake packed into one launch, the currents of the others carried on along their conductances.
- **Counted.** On `layout_rw` the CPU evaluates 142 of 535 million, 26.6%. A card evaluates all: 18.1 s on an RTX 3070, a third of the run, 1.1 on an H100.
- **Argued.** At most 13.3 of 56 s on a card whose double precision is 1/64; 0.8 of 21 on an H100. It was closed for small circuits, where an H100 takes 13 ms ([card-replay](#card-replay-replay-of-linear-models-on-a-card-discarded)).
- **Kill line.** Counted first, in the host's window: if over half are awake at an iterate of 12 steps at once, it is out.
- **The count.** Over all 542 rounds of `layout_rw` at 12 steps on a card, 59% had a terminal moved by more than 1 uV since they were last evaluated, 41% by 10 uV, 25% by 0.1 mV, 13% by 1 mV. 1 uV is the fixed threshold whose error is known (r5t-R1): over half, so out.
- **What would reopen it.** The CPU's budget a terminal (ce-budget), which was not counted at 12 steps, on a card poor in double precision.
- **Evidence.** [The count](../../../research/campaign/card/wait/README.md); [card report, section 11](../../../research/campaign/card/core/README.md).

### card-replay Replay of linear models on a card: DISCARDED
- **What it is.** Transistors that moved little are carried along their last linear model instead of evaluated (ce-budget).
- **What closed it (2026-12-23).** An H100 evaluates all of `digital_pll_use` in 13 ms of some 200 (priced from run 1's transistor); on an RTX 3070 it is 290 of 640 ms (measured).
- **Reasoning.** Lists of who is evaluated, a budget and its reset would be a layer around the one kernel that a datacenter card finds cheapest.
- **What would reopen it.** A card poor in double precision that has to pay for itself, as the RTX 3070.

### card-hosteval Transistors on the CPU, the solve on the card: DISCARDED
- **What it is.** The host evaluates with its own kernel and sends currents, charges and partials over the bus each round.
- **What closed it (2026-12-23).** 7.9 MB a round over the bus: 0.3 ms at best, where an H100 evaluates in 0.04 (argued from measured bus and evaluation rates).
- **Reasoning.** The copy grows with the window, the card's evaluation hardly does.
- **What would reopen it.** A model with no image for a card.

### card-living One kernel that lives through the loop: DISCARDED
- **What it is.** All of a round in one launch whose groups meet at barriers of their own, in place of a launch a phase.
- **What closed it (2026-12-23).** A meeting costs 1.2 to 1.4 us, a launch inside a graph 0.94 to 0.99, a queued one 2.2 (measured, RTX 3070).
- **Reasoning.** The transistor's 255 registers would also leave such a kernel one group a processor for every phase, however light.
- **What would reopen it.** A card on which a graph's launch costs over twice a meeting: `graph.cu` and `barrier.cu` in the paid run tell.

### card-cpp Card kernels in CUDA C++: DISCARDED
- **What it is.** Write the window's kernels in C++ for nvcc instead of Zig for Zig's own compiler.
- **What closed it (2026-12-23).** A row product 27.7 us from nvcc, 28.0 from Zig, the same bits (measured, RTX 3070).
- **Reasoning.** One source in Zig is also the host's oracle of the card, bit for bit.
- **What would reopen it.** A kernel where Zig's PTX is over a tenth slower.

### card-shuffle Chains through time by warp shuffles: DISCARDED for shared memory
- **What it is.** A step hands its sum to the next inside a warp by shuffles instead of by the group's shared memory.
- **What closed it (2026-12-23).** Shared memory and barriers are 1% dearer (measured, RTX 3070).
- **Reasoning.** One source has to serve both makers, and the host's run of it has no warps.
- **What would reopen it.** Chains no longer than a warp on a card where barriers are dear.
