# Verdicts: the builders' choices in the time loop and in skipping work

### D-D17 Evaluate once per instance class: DISCARDED

- **What it is.** Identical instances at identical inputs share one evaluation (P2).
- **Reasoning.** See D-RM4. The class key must include the lane's own fields once one is set, or lanes share a wrong evaluation (corrected 2026-12-22: this said two bugs were found; RM1 names it as a rejected key).
- **What would improve or reopen it.** See D-RM4.
- **Evidence.** Built after D17 as bypass's class key (RM1). Best number: see D-RM4. [DECISIONS D17](../../DECISIONS.md#devices), [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

**2026-12-22, campaign.** As D-RM4. [report](../../../research/campaign/evaluations/REPORT.md).

### D-6.2 P3, the residual-confirmed step: DISCARDED

**2026-12-22, campaign.** Prototyped (`D-6.2`): from the second iterate on, values alone, accepted where the current left at every node is under a tenth of reltol of what flows there. 1.23x fewer factors on the busy group (line: 1.4x) and **more** work in all, since half the questions are answered no and the point is evaluated again: 0.87x of the time on one core. **Killed.** Solving on the held factor instead of testing the residual (r3-P3) is the better form of the same idea. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Newton's last iteration usually only confirms the one before. P3 takes the step with the held factor, evaluates the residual alone at the new point and accepts if it is small, so the confirming iteration costs values without derivatives and no factor.
- **Reasoning.** ESpice rejected the same shape after corpus failures: an operating point 1.6e-6 of tolerance away grew to 60 times the current tolerance at the first transient point. P3 adds a structural guard (the full rule after the operating point and after breakpoints), tested on four toys. Its gain was 0.81 to 0.93 of the evaluation cost at the measured price of values against derivatives (0.56 to 0.62). It also needs an accuracy number of our own, which the owner's rule keeps off the reference path.
- **What it assumed.** Dual-number evaluations, where derivatives cost 40% of the call. In the 76 ns kernel derivatives come with the values, so skipping them saves less, while the skipped factor and assembly are now a larger share. Nobody has re-priced it.
- **What would improve or reopen it.** Price it again on the kernel and the lane factor before asking the owner. Kill under 10% of a busy transient.
- **Evidence.** Carries an accuracy number of our own, which brief 6.1 keeps off the reference path. Best number: no number here. [DECISIONS Brief 6.2](../../DECISIONS.md#brief-section-6-default-by-default). Code: missing.

### D-R5 Cubic Hermite dense output: TAKEN

- **What it is.** Third-order curve between accepted points, used for events and defect.
- **Reasoning.** Every accepted step already has end values and slopes, so a cubic through them costs nothing and is third order. Events are found on it and checked by one evaluation, with no rejected step.
- **What would improve or reopen it.** None.
- **Evidence.** Reproduces cubics. Best number: crossings within 2.5e-7 s at reltol 1e-3 (core). [DECISIONS R5](../../DECISIONS.md#the-registered-items-and-the-time-loop), [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/dense_output.zig`.

### D-R8 Checkpointed trajectory store: OPEN

**2026-12-22, campaign, both paths.** A feature's memory, plan step 5 with A6. The core must offer: a restart of the time loop from a stored point with the same steps, so that the matrices between two checkpoints can be made again.

- **What it is.** Keep checkpoints and recompute between them when the steps do not fit memory.
- **Reasoning.** The trajectory store keeps every step's matrices and refuses to drop one when full. Checkpoints (keep some steps, rebuild the rest by running forward again) were round 1's answer and were left out. The store has never been filled by a transient at all.
- **What it assumed.** Small tests. A 10,000-transistor run of 1,000 steps holds several GB (estimate here: 200,000 slots, two planes, 8 bytes), so the refusal will be the normal case once A6 runs.
- **Lesson.** The dependency was planned and then lost: A6 works on a store nothing fills.
- **What would improve or reopen it.** Fill the store first (PLAN step 5, A6), measure bytes a step, then choose square-root checkpointing if a 1k-transistor run exceeds 1 GB.
- **Evidence.** The store refuses a full record (`StoreFull`) instead. Best number: no number. [DECISIONS R8](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: `src/solver/integrate/trajectory.zig`; PLAN 5 A6.

**2026-12-22, campaign (machine).** Not now. Nothing fills the store yet. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-23.** The store is out of the code: `tnoise` keeps no matrices, only the points the run publishes, and linearises again ([r1-A6](05a-small-signal-periodic-envelope.md#r1-a6-noise-at-one-instant-by-an-adjoint-sweep-taken)). Checkpoints would now save published points, not `G` and `C`.

### D-T2 One pattern for operating point and transient: pointer to dec-T2

**Settled 2026-12-22.** One idea, one verdict: [dec-T2](02b-assembly-and-reductions.md#dec-t2-one-pattern-for-operating-point-and-transient-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; a session of `op` and `dc` alone drops the capacitors on branch `start` (ST7); best number second pattern costs 10 to 12 ms on the mesh (core).

- **What it is.** One symbolic step a topology.
- **Reasoning.** One pattern holds conductances and capacitances, so ordering is done once for the operating point and the transient. The cost: an operating point carries the capacitors' fill. ST7 drops them for sessions without a transient.
- **What would improve or reopen it.** See D-ST7b for the sessions that have one.
- **Evidence.** A session of `op` and `dc` alone drops the capacitors on branch `start` (ST7). Best number: second pattern costs 10 to 12 ms on the mesh (core). [DECISIONS T2](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/device/technique/charge_flux_mna.zig`.

### D-T3 ngspice's step control: pointer to dec-T3

**Settled 2026-12-22.** One idea, one verdict: [dec-T3](04a-steps-and-skipping.md#dec-t3-trapezoid-and-gear-2-on-ngspices-step-rules-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; 460, 111 and 432 points matched, times within 2e-15 s (core); best number grid equal to ngspice's.

- **What it is.** `cktterr.c` bound, `dctran.c` rules, order 1 to 2.
- **Reasoning.** ngspice's truncation bound, its constants (even their truncated decimals) and its rules after breakpoints, ported exactly. On three decks the accepted points agree to 2e-15 s. This is what makes every comparison fair: same steps, same iterations, only the cost differs.
- **Lesson.** The port summed charges per node where ngspice tests each device (D-SC1), and quiet circuits hid it.
- **What would improve or reopen it.** None.
- **Evidence.** 460, 111 and 432 points matched, times within 2e-15 s (core). Best number: grid equal to ngspice's. [DECISIONS T3](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T13](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/policy.zig`.

### D-SC1 Step bound on each device's own charges: pointer to dec-SC1

**Settled 2026-12-22.** One idea, one verdict: [dec-SC1](04a-steps-and-skipping.md#dec-sc1-step-bound-on-each-devices-own-charge-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; both simulators' bounds logged side by side; best number 25 rejected steps became ngspice's 5 on a busy case (PLAN step 0).

- **What it is.** `DEVtrunc` per device instead of per row sum.
- **Reasoning.** ngspice bounds the step on each device's own charge. The core first bounded the sum at each node. The sum adds every device's error after an edge and rejects steps ngspice takes; where charges cancel it accepts steps ngspice rejects. Both simulators' bounds were logged for every attempt, which settled it.
- **Lesson.** On a chain the two bounds differ at every attempt and still choose the same steps. Thirteen quiet cases agreed with ngspice for the wrong reason. A busy set must exist before a claim of parity.
- **What would improve or reopen it.** B5 still bounds per node, by design; nobody has compared it on busy circuits.
- **Evidence.** Both simulators' bounds logged side by side. Best number: 25 rejected steps became ngspice's 5 on a busy case (PLAN step 0). [DECISIONS SC1](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0), [DECISIONS SC2](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/device/assembly/step_charges.zig`.

### D-T10 TR-BDF2 with events and defect audit (B5): DISCARDED

**2026-12-23, judged again and taken out (DECISIONS SC15).**

**2026-12-23, judged on kinds of circuit (falls as a default).** With an idle divider in every deck, so that the plan takes it: 1.58 times the trapezoid's iterations at equal rms error on the mean of 48 families, logic 1.81, wires 1.99, rings 1.38, layouts 1.44; at defaults 0.34 of the error for 2.66 times the iterations. Time not measured. Card: the same, more dependent solves for the same error. [report](../../../research/kinds/README.md).

- **What it is.** Two stages a step, error-estimated, dense output.
- **Reasoning.** TR-BDF2 takes two solves a step, needs no history and so does not restart after an edge. At equal accuracy it took 1.53 to 1.91x fewer steps at 1.01 to 1.36x the iterations. The integrator is chosen when the circuit holds digital blocks.
- **What it assumed.** Judged by iterations, because an iteration was the cost. With kernels, lanes and replay an iteration is cheap and each step's fixed work (bound, history, output, prediction) is a larger share, so fewer steps are worth more. And the comparison was against a loop that restarts on every edge: busy logic is all edges.
- **Lesson.** Wall time of B5 was never measured on any case, only counts.
- **What would improve or reopen it.** After PLAN steps 1 and 2, run B5 pinned on `logic_1k` and `sram_1k` at equal error (measured against the fine reference). Kill under 1.2x wall. It leaves ngspice's grid, so it stays a mode the user or planner picks, never the reference.
- **Evidence.** 1.53 to 1.91x fewer steps at 1.01 to 1.36x the iterations, matched accuracy (core); chosen since 5d61a87 when the circuit holds digital primitives (OR5, undocumented). Best number: 1.91x fewer steps (core). [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/step_machine.zig`.

### D-T12 Predictor as the first iterate: TAKEN

- **What it is.** Newton starts on the line through the last two points.
- **Reasoning.** Newton starts on the line through the last two points, as ngspice does. It also decides where Newton stops: without it an edge was 5.4 mV off, with it 7.6 uV.
- **Lesson.** The first guess is part of the answer when the tolerance is loose.
- **What would improve or reopen it.** Quadratic predictor closed by round 5.
- **Evidence.** Without it an edge lay 5.4 mV from ngspice, with it 7.6 uV. Best number: as stated (core). [DECISIONS T12](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/analysis/tran.zig`.

### D-ML7a `acceptQ`: state commit and charges in one core pass: DISCARDED (nothing left to share)

- **What it is.** VerA's entry that shares the evaluation between `accept` and `q`.
- **Reasoning.** Accepting a step evaluated each device once more to update its remembered state and charges. VerA offers one call that does both, and the contract kept them apart. That call was 28% of all evaluations.
- **Lesson.** The cost was written down as "one more evaluation per accepted step" and nobody multiplied it out until an audit counted evaluations against ngspice.
- **What would improve or reopen it.** PLAN step 2 removes the evaluation altogether by keeping the last iteration's charges. BSIM4's latches move no value, so it applies.
- **Evidence.** The contract keeps the two apart, so a stateful batch pays one more evaluation an accepted step. Best number: no number. [DECISIONS ML7](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: missing.

**2026-12-22, campaign.** The question is gone: an accepted point needs no evaluation at all (r5-accept), so there is nothing for `accept` and `q` to share. [report](../../../research/campaign/evaluations/REPORT.md).

### D-RM2 Bypass evaluated in place over ranges: DISCARDED (for the packed list)

- **What it is.** Skip only runs of unmoved devices.
- **Reasoning.** Skipping scattered devices means moving their inputs and 142 outputs in and out of packed arrays, which cost 25 to 31% of an evaluation at 5,000 devices. Evaluating whole ranges that contain a changed device costs 5 to 17% and moves nothing.
- **What it assumed.** 1 us evaluations and 142 outputs. With 76 ns and 24 outputs both sides shrink; the choice must be measured again.
- **What would improve or reopen it.** First-order replay faces the same question at once. Test compact against ranges with the kernel at 10, 30 and 60% changed devices.
- **Evidence.** Gather and scatter of 142 outputs cost 25 to 31%. Best number: 4.8 to 17% overhead (core). [DECISIONS RM2](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/device/assembly/bypass.zig`.

**2026-12-22, campaign.** Measured again with 44 values and 80 ns, on the lists of real runs. With r5t-R1, 23, 48 and 70% awake at 10,000 transistors, whole blocks in place evaluate 1.37, 1.50 and 1.01 times the packed blocks. In place wins only where moving one value costs over 0.7, 0.9 and 0.0 ns; timed on two machines it costs 0.52 to 0.56, 0.56 to 0.64 and 0.50 (`pack_time.cpp`, EPYC 9654). So pack, but where most devices are awake, as in the array, neither gains. [report](../../../research/campaign/evaluations/REPORT.md), `batches.py`.

**2026-12-26, reopened by its own word** ("over some 70% of the devices awake") for `logic_10k_awake`, 79% awake. In place it lost again: groups of eight with five awake, evaluated whole, saved 3% there and cost `ring_10k` 6%, since the moving was an eighth of what stood beside an evaluation and not most of it. Taken instead: 64 neighbours that are all awake are moved whole, and nobody asleep is evaluated ([rb-columns](#rb-columns-what-an-evaluation-teaches-in-columns-at-fixed-places-whole-packs-carried-whole-taken)).

### D-RM4 Bit-equal bypass (P1) and class sharing (P2): DISCARDED

- **What it is.** Skip an evaluation whose inputs are the same bits.
- **Reasoning.** Bit-equal inputs almost never recur on BSIM4 (0.06 to 4.7% skipped); sharing equal devices took 12% off one chain and added 8 to 11% on sweeps.
- **What it assumed.** A toy model with exact repeats had promised 13x on memory and 2.1x on chains. Real voltages differ in the last bits.
- **Lesson.** Exactness was the owner's default, and exact keys cannot see "almost the same". First-order replay keeps the linear model within `vntol` and leaves 3.5 to 218x fewer evaluations on the 13 cases, 1.4 to 2x on busy logic (corrected 2026-12-22: these are other circuits than the bench cases above). The idea was right and the key was wrong.
- **What would improve or reopen it.** None for the exact key.
- **Evidence.** P1 skips 0.06 to 4.7% on BSIM4; P2 12% off a transient chain, plus 8 to 11% on sweeps. Best number: as stated (core). [DECISIONS RM4](../../DECISIONS.md#the-remaining-items-plan-phase-7), [FIDELITY row 21](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `src/solver/nonlinear/bypass.zig`.

**2026-12-22, campaign.** Closed for good on the host, and priced on a card. The exact key skips 0.06 to 4.7%; at vntol r5t-R1 skips 31 to 77% on the same busy circuits of 10,000 transistors. Finding equal states among devices takes a sort, which on a card is several dependent launches of 2.1 us each, to save at most 1.5 us of a 10,000-device launch. [report](../../../research/campaign/evaluations/REPORT.md).

**2026-12-28, the reason holds.** Counted again among awake transistors with evaluations at 1,500 to 2,100 instructions: equal to the bit are 1.04 times fewer on `logic_10k`, 1.00 on `mesh_600`, 1.01 on `sram_10k` with random data; 1.13 and 1.36 on two layouts, which are fingers side by side. What repeats does so within a microvolt ([r3-dedup](04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near)) or by the circuit's own symmetry, which is found before the run ([rep-fold](04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken)).

### D-RM1 Bypass key without the instance fields: TAKEN

- **What it is.** Compare unknowns read, the limiter's past and committed state; one writer of fields forgets the batch.
- **Reasoning.** The key is what the evaluation reads: unknowns, the limiter's past, committed state. Instance fields have one writer, which clears the batch.
- **Lesson.** The brief asked for fields in the key; measured, that doubled the traffic. The one-writer rule replaced it.
- **What would improve or reopen it.** Reuse for first-order replay, with a distance in place of equality.
- **Evidence.** Copying the fields doubled P1's memory traffic (60 words an element). Best number: 2x traffic avoided (core). [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

### D-SC3 Charges as whole columns, history rotated: TAKEN

- **What it is.** Step bound over contiguous columns in vectors; accepting a step swaps planes.
- **Reasoning.** Device charges are contiguous columns, so the bound runs in vectors with no index; accepting a step renames arrays in place of copying them.
- **What would improve or reopen it.** None.
- **Evidence.** Same bytes at every width. Best number: commit 18.2 to 1.7 us (PLAN step 2, prototype). [DECISIONS SC3](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/integrate/elements.zig`.

### NG-StepRows ngspice's own charges for the step of bipolars, JFETs, MESFETs, VBIC and the power MOS: DISCARDED

- **What it is.** A row each in `ruleOf`: every charge ngspice's `*trunc.c` tests, apart, in place of the sum at each node.
- **Reasoning.** A sum hides the charge that moves behind the larger one that does not; MOS levels 2, 3, 6 and 9 took steps up to 1.29 times too long until they had their rows.
- **Why not.** Here the sum is the stricter test. With the rows the accepted times follow ngspice 47's longer, and the error goes to ngspice's with them: 1.10 of today's over nine circuits, 1.13 to 1.45 over eight phases of three, for 1.6% fewer steps.
- **What would reopen it.** A circuit with one of these devices whose step after an edge is longer than ngspice 47's and whose error is above its own.
- **On a card.** The same steps, so the same verdict.
- **Evidence.** [DECISIONS SC17](../../DECISIONS.md). Code: none.

### ES-C3 One solve a step for linear circuits: TAKEN

**2026-12-24, built (DECISIONS SC16).** The second iteration runs on a new factor alone, where it tests something. Equal bytes in 90 of 90 runs; `rc` over a million steps 1.31 times faster on one core (2.7 times ngspice 47, from 2.0), other circuits of resistors and capacitors 1.21 to 1.26. Open: a circuit with inductors, which count as a device.

**2026-12-23, a circuit that asks for it.** VACASK's `rc`, a million steps of one resistor and one capacitor: 0.94 s ours, 1.26 VACASK, 1.82 ngspice 45.2 (one core), at two solves a step, so 1.9 times ngspice where 3 is the floor; against 47 1.04, 1.29 and 1.88 s, 1.8 times. Still not built. [rivals](../../../research/rivals/README.md).

**2026-12-22, campaign.** Prototyped (`ES-C3`) on two RC lines and two supply nets without a transistor (201 to 2,026 unknowns): the first solve is moved into the point, its charges are formed as the second iteration forms them, and the step is accepted. 462 solves become 231 on each, **the bits are equal**, and decks with devices are untouched. Class `exact`. Modelled: 1.63x of the loop on a line, 1.93 to 1.97x on a net; where the factor is already kept (K15) the solve is most of what is left. On a card it halves the dependent solves of a linear net, the only thing that waits there. [report](../../../research/campaign/iterations/REPORT.md).

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (gpu: closed: measured). The 0.98 to 1.02x is stage 1, which only skips the confirming factor; the core already keeps that factor (K15). Stage 2, one solve a step, was never timed anywhere (ESpice 18).

- **What it is.** With no nonlinear device, the first solve of a step is exact. The second iteration assembles and solves the same system again only because ngspice's rule never accepts a first iteration.
- **Reasoning.** ESpice proved the matrix bitwise unchanged at the second iteration on every step of three decks (over a million steps), and argued 1.37x if only the solve is skipped, 2x if the evaluation goes too. RSpice does it. In the core a device-free transient keeps its factor (K15) but still runs both iterations.
- **What it assumed.** That linear circuits matter. The 13 cases and the busy set have none, so nobody would notice. Extracted grids and package models are linear.
- **Lesson.** Read from ESpice's list as part of "one-solve linear tier, unsound", which was a different item; round 3's audit already corrected that confusion once.
- **What would improve or reopen it.** Publish the first solve when the circuit has no device batch; check the bytes against today's run. Exact, small. Kill if bytes differ.
- **Evidence.** In ESpice every step of three linear decks repeated an identical solve; est. 1.37 to 2x. Best number: 2x (argued). [06-open-issues, Order](../sources/espice/06-open-issues.md#order), [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer). Code: missing; `src/solver/linear/matrix/cache.zig` is half of it.

### ES-C2 Confirming solve on the held factor: pointer to ES-C2

**Settled 2026-12-22.** One idea, one verdict: [ES-C2](06c-linear-solver-reuse-solve-sweeps.md#es-c2-confirming-solve-on-the-held-factor-values-only-last-iteration-r5-s7-open-re-judge). Below is this lane's reading, kept for its numbers. Its ledger row said: status owner ruled out; census: no wrong accept at half the tolerance on 15 decks, 25 to 50% of factors saved; the corpus still needed a bound of our own; best number 50% fewer factors (measured, ESpice).

- **What it is.** Judge "converged" with the previous iteration's factor.
- **Reasoning.** The last factor of a step is computed only to say "converged". A census over 15 decks found that the previous factor gives the same verdict with no wrong accept at half the tolerance, saving 25 to 50% of factors. Built, the corpus was clean only with a bound a millionth of the Newton tolerance, because a tiny error at the operating point is amplified by C/h at the first step. A bound of our own breaks the owner's rule, so it was deleted.
- **What it assumed.** Factors that take 30 to 86% of a run (thick circuits).
- **Lesson.** A census of verdicts was not evidence about results. The failing quantity was the published point, not the yes or no.
- **What would improve or reopen it.** First-order replay with a held factor meets the same amplification. Its tests must include the first step after the operating point.
- **Evidence.** Census: no wrong accept at half the tolerance on 15 decks, 25 to 50% of factors saved; the corpus still needed a bound of our own. Best number: 50% fewer factors (measured, ESpice). [02-baseline, The confirming iteration](../sources/espice/02-baseline.md#the-confirming-iteration), [ESpice index, Ranking](../sources/espice/README.md#ranking). Code: none.

### ES-C4 Bypass keyed on what the model reads: pointer to es-C4

**Settled 2026-12-22.** One idea, one verdict: [es-C4](10c-device-evaluation-less.md#es-c4-espices-latency-bypass-and-its-key-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; BSIM4 misses 65 to 97% on eleven latch fields that move every step; best number 0.2 to 14.9% hits on BSIM4 (measured, ESpice).

- **What it is.** Leave fields out of the key that change without mattering.
- **Reasoning.** BSIM4's instance row changes every step through eleven latched fields, so a compare of bytes fails 65 to 97% of the time while the voltages moved in only 3 to 11%. The latches feed charges only, so they can leave a key for currents and slopes.
- **What it assumed.** An evaluation much dearer than its key.
- **Lesson.** The first iterate of a step is 25 to 50% of evaluations and was excluded by a rule for one old model. Ask which devices need a restriction, not which one might.
- **What would improve or reopen it.** Replay takes this over: key on voltages, take charges from the straight-line kernel, include the first iterate.
- **Evidence.** BSIM4 misses 65 to 97% on eleven latch fields that move every step. Best number: 0.2 to 14.9% hits on BSIM4 (measured, ESpice). [02-baseline, Why it misses](../sources/espice/02-baseline.md#why-it-misses), [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings). Code: see D-RM4.

### RS-Acc0 Accept at the first iteration: DISCARDED

**2027-01-01, the ground is gone for steps of our own, and it is in there.** Those give out the point after the update, and not ngspice's: [sh-once](04a-steps-and-skipping.md#sh-once-a-step-that-ends-after-its-first-iteration-taken). On ngspice's steps this stands.

**2026-12-22, campaign, both paths.** On a card: closed, counted: a step of logic_10k stands in a window of 32 for 6.4 rounds before it reaches the front (649 evaluations a device for 101 steps), so its first iterate is long gone when it could be accepted.

- **What it is.** RSpice evaluates at the new point, proves the residual and may stop at once.
- **Reasoning.** Accepting after one iteration needs a residual proof at the new point, so it saves only when the prediction was already right, at most 10% of steps in round 3's count, and it publishes another point than ngspice.
- **What it assumed.** ngspice's grid and iterates as the oracle.
- **What would improve or reopen it.** Replay makes the second iteration nearly free.
- **Evidence.** One-iterate accept fired on at most 10% of steps in round 3 and breaks ngspice's published point. Best number: at most 10% of steps. [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer), [r3 audit, 5.4](../sources/r3/audit/AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked). Code: none.

### RS-Volt Bound the voltage a device may move in a step: DISCARDED (not pursued: RSpice's licence)

**2026-12-23, the lead, to whom the owner left it.** Not pursued. The rule came from RSpice, whose present licence forbids such use, and everything from RSpice is left alone. No new run; the numbers below stay as they were measured on 22 December. This is no verdict on the idea's worth.

**2026-12-22, campaign (no worse).** At 0.4 V a step, one setting: iterations 0.96 to 1.0x of ngspice's on seven of eight small cases (1.09x fewer on pulse trains), errors 0.31 to 1.0 of ngspice's on all of them, never above. It passes its line (1.58x at equal error on sampler_100, 1.35x over the busy group) but as a default it buys accuracy, not speed. It costs a pass over the terminals. Card: the same grid, so nothing gained or lost. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** 0.4 V a step beside the truncation test.
- **Reasoning.** No reason recorded for or against. RSpice limits how far any device terminal moves in a step (0.4 V), which catches a gate that switches on and off inside one step. ngspice has no such rule.
- **What would improve or reopen it.** Only relevant to accuracy: `sram_100` shows ngspice itself 67 mV from the fine reference. Not for speed.
- **Evidence.** RSpice's rule; no source judges it. Best number: no number. [03-rspice, What RSpice is](../sources/espice/03-rspice.md#what-rspice-is). Code: none.

### RS-Grow Let the step grow four times on linear circuits: DISCARDED

**2026-12-22, campaign (worse).** Kill line 1.1x on circuits without a transistor: 0.63 on a line, 0.93 on a supply grid. At the defaults it saves 1.05 to 1.3x of the steps and pays with up to 2.1x the error: ngspice's truncation test hardly acts on nodes of a femtofarad (`chgtol` is ten times a gate's charge), so doubling is what holds the step behind a corner. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** RSpice's growth limit for device-free decks.
- **Reasoning.** No reason recorded beyond "it moves the grid". On a linear circuit after an edge the step could reach its bound in half the doublings.
- **What would improve or reopen it.** Count steps on a linear post-layout deck with 2x and 4x at equal error. Kill under 1.1x.
- **Evidence.** Ngspice's is 2. Best number: no number. [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer). Code: none.

### RQ-38 Transient on a stiff supply mesh: TAKEN (a defect of ours, fixed)

**2026-12-22, campaign (diagnosis).** The deck is right and nothing rings: ngspice and the testbed run it at 4 by 4, 8 by 8 and 18 by 18 cells, and with a mesh a hundred times stiffer, in 119 steps with none refused. The core failed because `assembly.limitedLanes` compared iterate and limited point bit for bit, while the model rebuilds the bulk of a transistor that conducts backwards as d + (b - d), one rounding away from b. The same test put into ngspice's loop (`ideas/RQ-38.cpp`) collapses on two of the meshes. Fixed on `main` by SC6. **Lesson.** One run of ngspice on the same deck would have named it a bug. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** BSIM4 cells on two RC meshes with a 10 fs time constant.
- **Reasoning.** Every mesh result in the project was an operating point: the one transient tried failed, and for three days the trapezoid ringing on a 10 fs mode was blamed. It was the limiting check. A transistor that conducts backwards on rails no source holds has its bulk rebuilt one rounding off, and the core refused every such iterate ([DECISIONS SC6](../../DECISIONS.md)). With that fixed the 4 by 4 mesh takes ngspice's steps, none rejected.
- **What it assumed.** The mesh's own capacitance of 20 fF a point at 0.5 ohm.
- **Lesson.** A failing case was parked as a request and the plan was then written from the cases that run. The cause written beside it was a guess; printing the refused values found the real one in one run.
- **What would improve or reopen it.** The decks are cases of `research/vs-ngspice` now (`mesh_16`, `mesh_16_stiff`, `mesh_100`, `mesh_600`). Use them for N2, tiles and dissection.
- **Evidence.** Failed after 405 iterations from 4 by 4 cells up; the refusals were all of the bulk, 1e-20 to 6e-19 V from the iterate. Best number: no time yet. [request 38](../../REQUESTS.md). Code: missing.

### R2-B5m Current balance as the wake rule for multirate: DISCARDED (ce-budget is the same rule for one device)

**2026-12-22, campaign, both paths.** The wake rule of r3-S1, bounded with it. ce-budget holds each model by its balance at its own terminals and wakes it when that breaks: the same rule at the grain of a device, 2.2 to 6.7x fewer evaluations on circuits of 10,000 transistors, no worse on twelve unseen ones. A sleeping part would save its factor and solve too, and those a held factor has already made small.

- **What it is.** Wake a quiet part when its interpolant no longer balances its boundary.
- **Reasoning.** Multirate failed because a sleeping part did not notice its neighbour. The proposal: hold the sleeping part by its interpolant and check at every fast step whether its boundary currents still balance; if not, wake it. It uses the current tolerance and no hop counts. The defect kernel is built for B5; nobody connected the two.
- **What it assumed.** Round 3 later measured LTE-only multirate dead (15 to 80 times the error) and a stamp ledger with gains of 0.5 to 2.5x in evaluations once a rail is shared.
- **What would improve or reopen it.** Replay takes most of multirate's gain (skipped evaluations) without its risk. Reopen only if, after replay, factor and solve of quiet parts dominate a large circuit.
- **Evidence.** "proposed, not prototyped"; aimed at the RC ladder that stopped multirate. Best number: no number. [round 2, B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction). Code: `src/solver/integrate/defect.zig` has the defect.

**2026-12-22, campaign.** The wake rule of r3-S1, and bounded with it. ce-budget is the same thought a device at a time: a model is let go when it no longer balances its terminals. [report](../../../research/campaign/evaluations/REPORT.md).

### R2-B5c Integrator chosen by cost: OPEN: re-judge

- **What it is.** TR-BDF2 when a step's fixed work exceeds 4 to 6 iterations.
- **Reasoning.** TR-BDF2 saves steps and costs iterations; it wins when a step's fixed work is worth more than 4 to 6 iterations. The rule exists in code and the planner replaced it by "are there digital blocks".
- **What it assumed.** Iterations at 1 us a device. With kernels, lanes and replay the iteration shrinks by about ten and a step's fixed work by less.
- **What would improve or reopen it.** Feed `choose` the measured cost of a step and an iteration after PLAN step 2. See D-T10 for the experiment.
- **Evidence.** `choose` is written; the planner reads only the digital share. Best number: 4.1 to 6.3 iterations (prototype). [round 2, B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction), [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `step_machine.choose`.

### BN-Print Step cap from the print step: TAKEN

- **What it is.** Ngspice's largest step is the print step or a fiftieth of the run.
- **Reasoning.** The cap is ngspice's and gives its grid. The ring cases sit on it for their whole run.
- **What it assumed.** ngspice's points as the oracle.
- **Lesson.** `two_time_scales` was meant to stress step control and measures assembly, since the cap hides the slow scale. A case that does not bind where it should tells you about the case.
- **What would improve or reopen it.** As a mode only: print from the dense output and let the error alone choose the step. Compare steps on `two_time_scales` at equal error.
- **Evidence.** Two bench cases never reach the step their error allows because the print step caps it. Best number: about 2,000 steps in 20 ns at 10 ps (core). [BENCH, 12](../../BENCH.md#12-the-transient-cases). Code: `src/solver/integrate/policy.zig`.

### rb-dealt Collect the awake transistors and deal them in packs of 64: TAKEN

- **What it is.** Replay used to hand out blocks of 256 transistors and evaluate the awake of each where they stood. Now one pass tests every block, lists the awake batch by batch, and the workers take packs of 64 from the list.
- **Reasoning.** What wakes lies together in a circuit, so equal blocks are unequal work: the busiest of four workers had 1.5 times its share of the evaluations.
- **Measured.** Four workers: `digital_pll` 0.94, `logic_10k` 0.97 of the run, evaluation alone 0.82 and 0.86; one worker 0.99 to 1.02. A first reading said it gave nothing; that run had been disturbed.
- **On a card.** All transistors of a window are evaluated: choosing costs more than it saves.
- **Evidence.** DECISIONS RB8; `research/audit/`.

### rb-columns What an evaluation teaches in columns at fixed places, whole packs carried whole: TAKEN

- **What it is.** Where nearly all transistors are awake, replay cost more than it saved: 1.29 times the instructions of a run without it on `logic_10k_awake`. An evaluated pack's outputs, its last partials and all it keeps now lie in one struct a worker, at places known when it is compiled; the batch's columns are carried to and from it one after the other, by whole vectors where 64 neighbours are all awake.
- **Reasoning.** 680 instructions stood beside the 981 of an awake transistor's equations. The first reading, that they carry it out and back one number at a time, was wrong: with whole vectors 590 were left. They were the rule's arithmetic and, more than that, some 80 pointers, tests and spilled registers around it.
- **Measured.** `logic_10k_awake` 0.831 of its time at one worker, 0.839 at four; instructions 0.812, `sram_10k` 0.862, `ring_10k` 0.913, `logic_10k` 0.954, no deck of 188 over 1.0003, not a byte moved.
- **On the way** (instructions of `logic_10k_awake`, main 1): groups of eight with at least five awake, all evaluated and the sleepers' results thrown away, 0.966, but `ring_10k` 1.056, `logic_10k` 1.011 and `sram_10k` 0.975; that with the columns named once a pack and the loops unrolled 0.875; at four lanes in place of eight 0.879, the arithmetic cheaper and the pointers dearer; blocks that are all awake not carried first 0.863; columns at fixed places and only whole groups of eight 0.840; whole packs beside the groups 0.820, by a `memcpy` 0.846; whole packs alone, the rest one by one in unrolled loops, 0.812, and the shortest of them.
- **On a card.** Nothing: every transistor of a window is evaluated there.
- **What would improve or reopen it.** `made.zig`'s columns are 45 KB, more than a first cache; half a pack was not tried. The transistors closed over inner nodes still learn in the old way.
- **Evidence.** DECISIONS RB10; `research/replay/awake.py`; trials 42 to 45 of `research/audit/trial.py`.

### rb-pause Learning paused for a transistor that is awake again and again: DISCARDED

- **What it is.** The lead's proposal was a run that stops skipping for some iterations where too few sleep. Its better form: each transistor counts its own evaluations in a row, and one that is awake time after time is evaluated without learning, for one, two, four or eight times, then learns once to see whether it may sleep.
- **Reasoning.** By the run is the wrong unit: `logic_10k_awake` switches at an edge every 100 ps, 185 of its 268 iterations have all awake and 29 nearly none, and a window meets both. By the transistor no lane looks at its neighbours and edges and rests differ. But one that has not learned is evaluated at the next iteration whatever it would have done.
- **Worked out**, not built, from who was awake in each iteration of seven circuits: once the learning is cheap (`rb-columns`: 220 instructions, an evaluation 1,350), the best of seven settings saves 2% of `logic_10k_awake` and under 1% of `sram_10k` and `ring_10k`, and costs elsewhere; the same settings with longer pauses cost `sram_10k` 3%. After two evaluations in a row only half are awake a third time. And bytes would move.
- **What would improve or reopen it.** A sign other than the count that says whether a transistor will sleep next, right in more than six of seven cases.
- **Evidence.** DECISIONS RB10.

### rb-lines A sleeper's rows off one line: DISCARDED as a gain

- **What it is.** A sleeping transistor's row entries come from one number a terminal and its block, 12 numbers in place of the 30 of its staged currents and charges.
- **Reasoning.** Bookkeeping is 18 to 30% of a run and stands waiting for data, so fewer numbers read should have been time won.
- **Measured.** 0.99 to 1.005 of the run. The numbers left out lay on cache lines that were fetched anyway for the others: a count of numbers is no count of lines.
- **What would improve or reopen it.** A layout that brings fewer lines, counted in lines before it is written.
- **Evidence.** DECISIONS RB8 (it stays in the code, being no longer than what it replaced); `research/audit/`.
