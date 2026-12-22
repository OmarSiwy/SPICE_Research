# Verdicts: host levers and shared candidates that the card and precision notes also name

These ideas belong to other topics; the owner of each file is named. They are here because ESpice's [implementation log](../sources/espice/13-implementation.md) and the round 1 and 2 reports are on this reading list, and nothing should be lost between two writers. ESpice's timings are walls of a program whose BSIM4 evaluation cost 900 ns, so "inside the noise" there often means "hidden behind evaluation".

### ES-C1 Supernode panels and tiles on the host: TAKEN

**What it is.** Apply runs of source columns of one supernode together in the refactor, then tiles of several target columns. Owner: `linear`.

**Reasoning.** 2.11x on a thick factor's phase at 8 lanes, 1.10 to 1.39x on 1k decks, and about 5% lost on thin chains, so a factor takes panels only when runs hold 0.7 of its pairs. ESpice closed tiles because its stored source order differs between neighbouring columns; the core built them bitwise.

**Lesson.** "Closed: no tile found" was true of one storage order, not of the idea.

**Evidence.** [espice 13: Wave 3 binary: C1 and C5 by phase](../sources/espice/13-implementation.md#wave-3-binary-c1-and-c5-by-phase), [espice 13: Wave 3 censuses](../sources/espice/13-implementation.md#wave-3-censuses), [PLAN: Step 4. The linear solver](../sources/lead/PLAN.md#step-4-the-linear-solver)

### ES-C2 Confirm on the held factor: DISCARDED (owner)

**What it is.** Accept convergence with a solve on an old factor.

**Reasoning.** Safe on the corpus only at a millionth of the Newton tolerance, where little is left to accept. The operating point's tiny error was multiplied by C/dt at the first step.

**What it assumed.** The rule (no accuracy number of our own) does not depend on cost.

**Lesson.** Three criteria in a row each needed a new number: a sign the idea and the acceptance test do not fit. Its unit test could not see the failure; a corpus run did.

**Evidence.** [espice 13: C2 on the corpus](../sources/espice/13-implementation.md#c2-on-the-corpus), [espice 14: What this repository already measured](../sources/espice/14-precision.md#what-this-repository-already-measured)

### ES-C3 Linear circuits: one confirm per factor: DISCARDED

**What it is.** Skip the confirming factor on a linear circuit.

**Reasoning.** 0.98 to 1.02x on every deck.

**What it assumed.** ESpice's decks were nonlinear or dominated by other work. On a linear RC grid it removes half the factors.

**Next.** One line in the linear path if a large linear transient becomes a case.

**Evidence.** [espice 13: Wave 2, one ReleaseFast binary](../sources/espice/13-implementation.md#wave-2-one-releasefast-binary)

### ES-C4 Tolerance bypass with a windowed review: DISCARDED (replaced)

**What it is.** Replay a device's stamps when its inputs moved less than a tolerance, with a review that turns the scheme off when hits are rare.

**Reasoning.** 1.13 to 1.22x on memory decks, 0.86x on a diode deck. The review kept it off for nine tenths of each run, so its hit counts described 3% of the evaluations.

**What it assumed.** PLAN 1C replays the linear model with the charge handled exactly, keyed to `vntol`, and measured 3.5 to 218x fewer evaluations on quiet cases.

**Lesson.** A hit rate was read as a share of the run when it was a share of the time the lever was on.

**Evidence.** [espice 13: Wave 5 binary: C4, first look](../sources/espice/13-implementation.md#wave-5-binary-c4-first-look), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)

### ES-C5 Solve and update at lane scale: DISCARDED

**What it is.** Triangular solves on threads, by supernode or by subtree.

**Reasoning.** 0.23 to 0.87x. A serial solve took 0.1 to 1 ms and each barrier a level's worth of it.

**What it assumed.** Barriers fell to 0.9 us, but our solves fell to 2.7 us. It still loses.

**Next.** Several right-hand sides at once, or the time axis (WIN).

**Evidence.** [espice 13: Wave 3 binary: C1 and C5 by phase](../sources/espice/13-implementation.md#wave-3-binary-c1-and-c5-by-phase)

### ES-C6 More than 8 evaluation lanes: TAKEN

**What it is.** More than 8 evaluation lanes, parking after 256 spins, at most 16 a query. Owner: `device`.

**Reasoning.** 1.10 to 1.19x, the largest exact gain on 1k decks at 8 lanes.

**What it assumed.** PLAN 1B replaces the mechanism: one parallel region per analysis, spin then yield.

**Evidence.** [espice 13: Wave 2, one ReleaseFast binary](../sources/espice/13-implementation.md#wave-2-one-releasefast-binary), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)

### ES-C7 The reduce forms A and the companion rows: OPEN: re-judge

**What it is.** Let the reduce write `A = G + alpha C` and the companion rows directly.

**Reasoning.** 1.00 to 1.04x, inside the noise.

**What it assumed.** Evaluation then took most of the pass. With 76 ns evaluations assembly is a visible share: R5 lists forming `G + alpha C` in the kernel itself, 24 outputs to 15 for 3 ns, as "build if assembly still shows".

**Next.** Read the assemble region after 1A. Kill line: under 5% of a pass.

**Evidence.** [espice 13: Wave 3 censuses](../sources/espice/13-implementation.md#wave-3-censuses), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### ES-C8 Reorder when pivots leave the diagonal: DISCARDED (replaced)

**What it is.** When pivots leave the diagonal, reorder with the chosen pivots on it, and keep the new order if `pairs / 8 + longest path` falls.

**Reasoning.** 42.2 to 30.3 s on one thick deck and nothing or worse elsewhere. Matching on the diagonal first removes the cause (PLAN step 4). Owner: `linear`.

**Lesson.** Neither fill nor pair count ranked two orders correctly; at 8 lanes the shape of the graph did.

**Evidence.** [espice 13: Wave 5 binary: C8 by part](../sources/espice/13-implementation.md#wave-5-binary-c8-by-part), [espice 13: Wave 3 binary: the C8 guard](../sources/espice/13-implementation.md#wave-3-binary-the-c8-guard)

### ES-C8b Rung budget and cycle watch in the ladder: DISCARDED

**What it is.** Shorter iteration budgets on stepping rungs of the operating-point ladder, and a watch that stops cycles.

**Reasoning.** No budget serves both 10k chains; one circuit of 958 cycles. The cause is the unbounded update (ES-DVOPT).

**Lesson.** One run of the BSIM4 chain is a lottery: 11 of 30 runs with gmin moved by 1% fail plain Newton. Compare such circuits over samples, never over one wall time.

**Evidence.** [espice 13: Wave 5 binary: C8 by part](../sources/espice/13-implementation.md#wave-5-binary-c8-by-part)

### ES-DVOPT Bound on the Newton update (`dv`): OPEN

**What it is.** Clamp each node's change per Newton iteration (HSPICE's `DV`), counting a clamped iteration as limited, never accepted.

**Reasoning.** PSP103 has no limiter: 154 of 611 iterations on one chain move a node by over 1 kV. Built in ESpice as an option; its sweep on the four 10k decks was announced and never run. Owner: `solve`.

**Next.** Sweep 0.5, 1 and 2 V on PSP103 operating points. Kill line: under 20% fewer iterations, or one circuit that stops converging.

**Evidence.** [espice 13: Open decision: a bounded Newton update on the st](../sources/espice/13-implementation.md#open-decision-a-bounded-newton-update-on-the-stepping-rungs), [espice 13: Decisions of 2026-11-11](../sources/espice/13-implementation.md#decisions-of-2026-11-11)

### ES-N1 Trailing block of a thick factor on every lane: DISCARDED

**What it is.** Factor the last 256 columns of a thick matrix panel by panel on every lane.

**Reasoning.** 27.0 to 23.8 ms on one deck, where a better order gave 20.8. After an exact fix it was admitted on two more decks; whether it pays there was left as "a timing question" and never timed.

**What it assumed.** Tiles and the order cover the same columns now.

**Evidence.** [espice 13: Wave 6 binary: what the LU levers decide](../sources/espice/13-implementation.md#wave-6-binary-what-the-lu-levers-decide)

### ES-N2 FMA in the LU kernels: OPEN

**What it is.** Fused multiply-add in the factor's kernels.

**Reasoning.** Never built: it changes bits once. ESpice also feared losing equality with the card.

**What it assumed.** That fear is unfounded if both sides fuse, since cards have the operation. Compute binds in tiles, where fusing halves the instructions (argued).

**Next.** Time the tile kernel with and without. It needs one new reference for every width. Kill line: under 1.2x on the mesh.

**Evidence.** [espice 13: Later](../sources/espice/13-implementation.md#later), [espice 16: 3. Levers of this branch](../sources/espice/16-gpu-parity.md#3-levers-of-this-branch)

### ES-N3 One charge evaluation a step: TAKEN

**What it is.** Do not evaluate again at acceptance; use the last pass's charges. Owner: `solve`.

**Reasoning.** 1.03 to 1.11x in ESpice; the core's prototype cut runs to 0.89 to 0.93.

**Evidence.** [espice 13: Wave 2, one ReleaseFast binary](../sources/espice/13-implementation.md#wave-2-one-releasefast-binary), [PLAN: Step 2. What is left around the model](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model)

### ES-N4 FMA bodies of exp, log and pow per CPU class: DISCARDED (replaced)

**What it is.** Separate bodies of `exp`, `log` and `pow` for processors with fused operations.

**Reasoning.** 1.38, 1.24 and 1.64x, at the price of one set of bits per processor class. Table-free functions (R5-K5) give one body and more speed.

**Evidence.** [espice 13: Decisions of 2026-11-11](../sources/espice/13-implementation.md#decisions-of-2026-11-11)

### ES-N6 Exact latency for charge and limit passes: DISCARDED

**What it is.** Skip charge and limiting passes whose inputs kept their bits.

**Reasoning.** 1 to 2% up on MOS1, 1 to 2% down on BSIM4, though 44 to 95% of charge passes qualified: checking cost what it saved.

**What it assumed.** The straight-line kernel returns charges with the currents, so there is no separate pass to skip.

**Evidence.** [espice 13: Wave 5](../sources/espice/13-implementation.md#wave-5)

### ES-N7 Step bound in lanes: DISCARDED (replaced)

**What it is.** The step bound's minimum in lanes.

**Reasoning.** No effect: 17 to 21 ns a charge state came from a chain of eight divisions, not from the minimum.

**Lesson.** The vectorised part was not the part that cost.

**Evidence.** [espice 13: Wave 3 censuses](../sources/espice/13-implementation.md#wave-3-censuses), [PLAN: Step 2. What is left around the model](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model)

### ES-N8 Lane-affine claims for stamp chunks: TAKEN (inside PLAN 1B)

**What it is.** The worker that stamped a chunk also reduces it. Owner: `device`.

**Reasoning.** Inside the noise in ESpice at 8 lanes. The core's plan gives each worker its devices and its rows for the whole analysis.

**What it assumed.** Judged against 900 ns evaluations; cache-line hand-offs matter more now.

**Evidence.** [espice 13: Wave 2, one ReleaseFast binary](../sources/espice/13-implementation.md#wave-2-one-releasefast-binary), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)

### ES-N9 Operating-point full factors per lane: DISCARDED

**What it is.** Fresh operating-point factors on subtrees in parallel.

**Reasoning.** Only 19.5% of the pairs lie below the cut on the one slow deck; reordering removed the cost instead (17.5 to 5.1 s).

**What it assumed.** The census was taken on a bad order and never repeated on the good one.

**Evidence.** [espice 13: Wave 3 censuses](../sources/espice/13-implementation.md#wave-3-censuses)

### ES-ENV No environment variable makes a choice: TAKEN

**What it is.** No environment variable makes a choice; options and the price model do.

**Reasoning.** ESpice had 37, of which 15 undocumented, and tests that set them process-wide.

**Evidence.** [espice 19: The variables](../sources/espice/19-environment.md#the-variables), [espice 19: Read with no doc](../sources/espice/19-environment.md#read-with-no-doc)

### ES-BUILD Build-speed fixes: OPEN

**What it is.** Keep absolute paths out of shared build options, and environments out of run steps, or nothing caches.

**Reasoning.** 0.44 s against 10 s a step in the model compiler's build. Not checked on this core.

**Next.** Run `zig build test` twice unchanged, and from a second worktree. Owner: `machine`.

**Evidence.** [espice 13: Found while implementing](../sources/espice/13-implementation.md#found-while-implementing)

### A1 Rail-torn Krylov: DISCARDED

**What it is.** Tear supply meshes into their own block as a preconditioner.

**Reasoning.** Halved by a fair ordering of the baseline, then failed its fill test on six real designs, because signal wires, not the supply, carry the fill. Owner: `linear` (N2 took over).

**Lesson.** Judged first on a synthetic family with exact 5x5 cells and against a poor ordering.

**Evidence.** [r3 audit: (b) B1 on real designs, and the work built on B1](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1), [round 2: A1. Rail-torn block-triangular Krylov: **stands,](../sources/lead/RESEARCH-challengers-v2.md#a1-rail-torn-block-triangular-krylov-stands-at-about-half-the-claimed-ratio-superseded-by-b1)

### B1 Mesh-once torn Krylov: DISCARDED

**What it is.** A1 with one f32 mesh factor per topology.

**Reasoning.** 15 to 48x on the synthetic family; about 2x on real designs, with a failed fill test on all six.

**Lesson.** As A1: the count was right, the family was not.

**Evidence.** [r3 audit: (b) B1 on real designs, and the work built on B1](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1), [r4 audit: Changes to the brief, verified](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified)

### A4 Shared-factor ensemble Newton: TAKEN (pinned)

**What it is.** All Monte Carlo lanes iterate on the nominal circuit's factor. Owner: `solve`.

**Reasoning.** Same answer with 1.7x the iterations and no factors, on a toy at DC. On a card it was modelled at 27x a sample; the shared solve is bound by bytes, so expect less.

**What it assumed.** Lanes that switch at other instants break it. Only a DC toy was run.

**Evidence.** [round 2: A4. Shared-factor ensemble Newton: **strengthene](../sources/lead/RESEARCH-challengers-v2.md#a4-shared-factor-ensemble-newton-strengthened-on-h2-fused-into-b4), [r3 hardware: 1.10 The model numbers behind B2, B4 and B6](../sources/r3/hardware/REPORT.md#110-the-model-numbers-behind-b2-b4-and-b6)

### A5 Control variate and importance sampling: TAKEN (pinned)

**What it is.** Use the adjoint's linear model as a control variate and to shift samples toward failure. Owner: `solve`.

**Reasoning.** 305x fewer passes for a mean with six smooth parameters. Unbiased whatever the correlation.

**Evidence.** [round 2: A5. Control-variate and importance-sampled Monte](../sources/lead/RESEARCH-challengers-v2.md#a5-control-variate-and-importance-sampled-monte-carlo-stands-fused-into-b4)

### A6 Adjoint sampled noise: TAKEN

**What it is.** Noise at one instant by one backward sweep over a stored transient. Owner: `solve`.

**Reasoning.** Two transients in place of hundreds of lanes. K outputs are K right-hand sides on the same factors, a shape cards like; never tried.

**Evidence.** [round 2: A6. Adjoint sampled noise: **stands on all three](../sources/lead/RESEARCH-challengers-v2.md#a6-adjoint-sampled-noise-stands-on-all-three-classes), [PLAN: Step 5. Close the gaps to the original architect](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan)

### A7 Load-line junction limiter: OPEN

**What it is.** Limit a junction to the crossing of its curve with the circuit's load line. Owner: `solve`.

**Reasoning.** 4 against 8 iterations on two junctions. Extended to transistors it failed on 7 of 9 circuits.

**Next.** Junction-only circuits; no case of ours is.

**Evidence.** [round 2: A7. Load-line junction limiter: **weakened in sc](../sources/lead/RESEARCH-challengers-v2.md#a7-load-line-junction-limiter-weakened-in-scope-keep-the-hook), [r3 audit: 5.4 Dead (measured, and reproduced here unless m](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### A9 TR-BDF2 with commit and rollback: TAKEN (as B5, pinned)

**What it is.** TR-BDF2, a one-step method that needs no restart after events, with commit and rollback of device state. Owner: `solve`.

**Reasoning.** Its famous 165 against 583 steps were at twice the error. At equal accuracy it takes 1.5 to 2.6x fewer steps and 0.7 to 1.2x the iterations.

**Lesson.** Compared at unequal accuracy for a whole round.

**Evidence.** [round 2: A9. TR-BDF2 with a commit/rollback protocol: **w](../sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy)

### A10 Event-scoped multirate: OPEN

**What it is.** An event shortens the step only for the part of the circuit it can reach. Owner: `solve`.

**Reasoning.** 24.5x fewer unknown-solves on one deck and a failed oracle on an RC ladder. On a card it would destroy the batch.

**Evidence.** [round 1: A10. Event-scoped multirate](../sources/lead/RESEARCH-challengers.md#a10-event-scoped-multirate), [round 2: A10. Event-scoped multirate: **stands as blocked](../sources/lead/RESEARCH-challengers-v2.md#a10-event-scoped-multirate-stands-as-blocked-scoped-to-h0)

### A12 Mode-cached piecewise-linear exponential engine: OPEN

**What it is.** Treat a converter as linear between switching events and step exactly from event to event, caching one factor per switch pattern. Owner: `solve`.

**Reasoning.** Argued: 2 to 4 events a cycle instead of tens to hundreds of steps. Never tried; needs piecewise-linear devices, which is a modelling choice.

**Next.** A buck converter against `.tran` at equal accuracy.

**Evidence.** [round 1: A12. Mode-cached piecewise-linear exponential en](../sources/lead/RESEARCH-challengers.md#a12-mode-cached-piecewise-linear-exponential-engine)

### A13 Pull-style assembly: TAKEN

**What it is.** Each matrix slot gathers its contributions in a fixed order.

**Reasoning.** Same bits at any thread count and on cards. Assembly fell from 5.0 to 0.14 ms with 24 outputs (prototype).

**Evidence.** [round 1: A13. Pull-style assembly from a contribution map](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map), [PLAN: Step 2. What is left around the model](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model)

### A14 Linearly implicit steps for ensembles: DISCARDED

**What it is.** One linear solve a step and no Newton loop, so lanes never idle. Owner: `solve`.

**Reasoning.** 2.2x the error on logic circuits.

**What it assumed.** Only as the first level of B4, which removes the bias.

**Evidence.** [round 1: A14. Linearly implicit steps for ensembles (fixe](../sources/lead/RESEARCH-challengers.md#a14-linearly-implicit-steps-for-ensembles-fixed-work-per-lane), [r3 audit: 5.4 Dead (measured, and reproduced here unless m](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### B4 Multilevel Monte Carlo on a shared factor: TAKEN (pinned)

**What it is.** Monte Carlo in levels: nearly every sample stops after one pass on the shared factor, a few run deeper and remove the bias. Owner: `solve`.

**Reasoning.** 580x fewer passes for the mean on a toy, and within 1.7x of its own floor. Real circuits and tails untested.

**Evidence.** [round 2: B4. Iteration-level multilevel Monte Carlo on a](../sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint), [PLAN: Step 5. Close the gaps to the original architect](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan)

### B5 One step machine with dense output: TAKEN (pinned)

**What it is.** One step machine: integrator by cost, events found on the step's interpolant, an audit of the residual between points. Owner: `solve`.

**Reasoning.** 1.53 to 1.91x fewer steps in the core. Never chosen, because nothing fills the feature its admission reads.

**Lesson.** Built and unreachable.

**Evidence.** [FIDELITY: 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table), [round 2: B5. One step machine with dense output: a cost r](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction)

### Y1b Block low-rank as a preconditioner at 1e-2: OPEN

**What it is.** Compress wide fronts to low rank at 1e-2 and use the factor as a preconditioner. Owner: `linear`.

**Reasoning.** At 1e-4 the ranks leave 0.60 to 0.74 of the dense work. The 1e-2 form was only listed.

**Evidence.** [brief: 2.5 The state of the research](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research), [brief: 2.2 ESpice (https://github.com/Scouren/ESpice)](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice)

### R3-PIPE Time pipelining on idle cores: OPEN: re-judge

**What it is.** Start step n+1 on another core from a prediction before step n is confirmed. Owner: `solve`.

**Reasoning.** Published at 1.33 to 2.26x on 2 to 4 threads. Closed because a pass falls to 3 to 4 us, too short to hand over.

**What it assumed.** A barrier costs 0.9 us, a quarter of such a pass. The window (WIN) is its general form with exact coupling and is under study.

**Evidence.** [PLAN: Not built, and why](../sources/lead/PLAN.md#not-built-and-why)
