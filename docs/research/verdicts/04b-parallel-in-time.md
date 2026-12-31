# Verdicts: making steps independent (windows, pipelines, parallel in time, relaxation, multirate)

Topic file: [04-transient-and-time.md](../04-transient-and-time.md). The owner's question, 2026-12-22: iterations and steps are both sequential; can an architecture make steps independent, since hardware has arithmetic to spare? Rounds 1 to 4 answered "nothing on a CPU" for parallel-in-time, on toy circuits, with 900 ns evaluations and one GPU lane 120 times slower than a core. This file re-judges each method. What decides is not the arithmetic any more but three counts: **rounds** (dependent parallel evaluations), **the sequential sweep** that couples the steps, and **convergence when a transistor switches**.

### r5w-W Newton over a window of time steps: TAKEN (building; with ce-publish)

**2026-12-29: the kill line is not met, measured alone; the window stays under its pin and is the card's.** `kill_line.py` on 16 threads of a quiet Zen 2 (others: 16% of a core), against the loop at its best: 1.35, 1.43, 1.53 and 1.33 at 100 transistors (`ring`, `logic`, `sram`, `sampler`), 0.82, 0.52, 0.86 and 0.72 at 1,000. The line asks for 1.5 on four of the eight; one has it. So a window gains a third to a half where a run takes 3 to 10 ms, on all 16 cores, and loses where a run is long.

**2026-12-28: closed for processors at today's prices.** Since replay went into the loop a window of 16 takes 1.7 (`ring_100`), 2.0, 2.3, 2.6 to 3.4 (1,000 transistors), 2.9 (`digital_pll_use`) and 4.8 (`logic_10k`) times the loop's instructions. `kill_line.py` on 16 threads of this Zen 2, others at work on it: 0.60 to 1.02 of the loop at its best on the eight circuits, at W = 8 0.80 to 1.12; the line asks for 1.5 on four. An indication, for the machine was loaded. [Record](../../../research/parallel/README.md).
**2026-12-28, status set by what the core has.** Built (`src/analysis/window/`, DECISIONS TW1 to TW11) and off: a pin runs it, no default does, for its line, 1.5 times the loop on 16 real cores, has not been run in the core. On a card the window is the path (TW12).

**2026-12-22, campaign (no worse).** **Width.** Dependent rounds at W = 8, 16, 32, 64 are 218, 156, 125, 93 on `logic_1k` (ngspice 1,180), 61, 43, 35, 26 on `sram_1k` (346), 104, 69, 44, 30 on `sampler_1k` (662), 74, 41, 25, 24 on `ring_1k` (507); iterations grow to 4.7, 4.0, 2.6 and 2.6x at W = 64. 16 cores want W = 8 to 16, a card 64. In this version W = 8 takes 421 steps on `logic_1k` for ngspice's 416 and errs 1.4x as much along lines; the card batch's commit 7d50052 keeps the grid. **Step rules in a window.** Crossing corners saves a fifth of the rounds and is worse than ngspice; [RS-Volt](12f-time-loop-and-skipping-decisions.md#rs-volt-bound-the-voltage-a-device-may-move-in-a-step-discarded-not-pursued-rspices-licence) costs up to 18% more rounds and errs less. A Rosenbrock method ([c-ros3p](04a-steps-and-skipping.md#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default)) has no iterates to overlap, so the two exclude each other. [report](../../../research/campaign/steps/REPORT.md).

**2026-12-22, campaign, both paths.** What a window loses to steps it guesses wrong. If it knew the accepted steps, rounds at a window of 32 would fall from 30 to 16 on `sram_10k`, 112 to 72 on `logic_1k`, 23 to 20 on `logic_10k`, and not at all on chains and rings; at a window of 16 from 222 to 131 on an SRAM of four cycles. Most often the first wrong step is the one behind a corner, a tenth of the step wanted before it was cut to land there. Five guesses of it were counted and all are dead by their line of 20%: the bound of the round before; the last time at the same corner of the same source; the last corner of any; the last cycle; the window's own last estimate. They make `logic_1k` 6 to 46% worse, and on two decks of several cycles the best of them, the last cycle, saves 6 and 10%. What the unsolved iterates say is the better guess already. The gain is there for whoever finds the exact step sooner. [counts](../../../research/campaign/paths/logs/corner-2.txt).

**Decided 2026-12-22 by the owner, as the lead relayed it: build it now**, without waiting on the patent question. Status `building`, branch `window`. In this order, each landing on its own: a pure step clock; a team of threads that stays awake (plan item 1B) with point-to-point flags; the window, one step a lane, dealt round-robin, W at most the team's size; its limits; admission by the planner. W = 1 must stay today's loop byte for byte.

**2026-12-22, built in the core as a pin (`window=<W>`), the kill line not run.** With the published point (`ce-publish`) in every window wider than one, and no way to have one without the other. The loop's accepted and rejected steps in all 12 cases at W = 4, 8 and 16; at W = 16 7.1 to 9.3 times fewer rounds than its iterations for 1.69 to 2.21 times the evaluations. Indicative only, shared machine, 4 threads of 2 cores, W = 4: 1.50 to 1.77 over the loop at 100 and 1,000 transistors, 1.17 to 1.35 at 10,000 (BENCH 29). Next: `research/window/real_cores.sh` on 16 real cores.

**2026-12-22, later, commit e5fc98c.** Rounds at W = 16 are 7.5 to 12.5 times fewer than the loop's iterations, for 1.23 to 1.98 times the evaluations. Added error on the testbed's 21 fast cases at W = 4, 8, 16: **failed on 1 of 63** at 160a1b9 (`logic_100_rc`, W = 4, one step fewer), because the next step's bound was read from the charges before the last update; 63 of 63 pass since it is read after it. Asked apart: is the window the loop's method (steps equal to 1e-6)? **Fails on 6 of 63**, all counts equal, 7.6e-6 at most; that is where Newton stops, since at 10,000 times tighter tolerances all six agree to 3.3e-9. Does the updated point in the loop leave the total error within 0.5% of ngspice's? **Fails on 9 of 21**, worst 8.7% on `latch`, on the same grid to the last bit in 8 of the 9: ngspice's leftover had cancelled part of the grid's own error there (BENCH 29).

**Kill line, in the core:** at least 1.5x at 16 real cores over the plain loop on the same team, on at least four of the eight busy cases. Under it the window stays a pinned option, with the reason recorded here.

**Tested 2026-12-22 (check): passed the study's kill line.** The study finished after this verdict was written; what follows below is the state before it.

- **Counts, real BSIM4 with ngspice's limiting, breakpoints, truncation test and grid rule** ([window 2](../sources/r5/window/REPORT.md#2-counts-on-real-circuits-question-1)): at W = 8, 5.2 to 6.9 times fewer sequential rounds for 1.3 to 1.6 times the evaluations; 4.0 to 4.4 for about double where the truncation test sets the steps, which is the honest case.
- **Real cores, 16 threads** ([log](../../../research/window/logs/real-cores-2026-12-22.md)): 1.45 to 3.75 times the loop of plan items 1A, 1B and 1C at its best thread count, at W = 16; at least 1.5 on 6 of 6 cases (Intel) and 6 of 8 (EPYC across two L3s). 100 transistors gain 2.3 to 3.8, 1,000 gain 1.5 to 2.2. **Basis:** hand-offs, flags and data motion are real; evaluation and factor are stand-ins timed to measured costs; neither side has run in the core.
- **It must walk.** The sweep passes from the core that owns one step to the core that owns the next, and each step starts its next evaluation at once. With ordinary barriers it gives 0.84 to 1.07 at 1,000 transistors on EPYC. On one core it loses 7 to 21% (modelled).
- **W** as wide as the core count was best on real cores; the model had said half of it. W comes from the circuit and the plan, never from the free cores: answers are bitwise in workers, not in W.
- **Accuracy.** Every published step passes ngspice's own test against the published step before it. Error against a fine run equals ngspice's on the four cases compared.
- **Closed inside it:** clipping near the rails, keeping a guessed grid (431 mV of error against 46), chord Jacobians (65 rounds to 752), joining only when the last step is near converged.
- **Before building.** (1) US 10,282,498 is listed active to 2037 and reads close by page summary; the owner decided to go on ([14](../14-references-and-patents.md#open)). (2) 1B must allow a whole step as a unit of work and have point-to-point flags; 1C's replay reference belongs to a (transistor, lane) pair ([window 8](../sources/r5/window/REPORT.md#8-architecture-question-7)). Retrofitting either is the expensive path.
- **Prior art.** The split of the work was published in 1988 (Saleh, White, Newton, Sangiovanni-Vincentelli); the sliding front with ngspice's grid rule is ours as far as the study found.


- **What it is.** Iterate W consecutive steps together: evaluate and factor all of them in parallel, then couple them exactly by one forward sweep of W linear solves; converged steps retire at the front and extrapolated ones join at the back. The Jacobian of W steps is block bidiagonal in time: step k's block is `C/h + G/2` at its own iterate and its coupling to step k-1 is known. So the W device evaluations, assemblies and factors do not depend on each other, and one pass of W solves gives the exact Newton update of the whole window. W = 1 is SPICE's Newton. **Status: never tested on real circuits, study running** (`/home/claude/work/r5/window/`, first toy results only).
- **Reasoning.** On toys (smooth MOS model, fixed trapezoid steps, no limiting) W = 8 needs 3.9 to 7.8 times fewer rounds and W = 16 3.9 to 14.5, for 1.0 to 3.5 times the evaluations, with waveforms equal within 2e-7 V. It works on a ring (oscillation) and on latches (positive feedback). Larger steps gain less: at 8 ps a step the chain's gain stops at 3.9 whatever W is. My arithmetic with the toy's gains and measured costs, without replay: 2.2 and 3.4 times faster than threads inside a step on 100 busy transistors at 16 and 64 cores, 1.3 and 1.7 at 1,000 transistors.
- **Assumed; does it still hold?** Nothing to re-judge: no round asked. The nearest discards used an averaged Jacobian ([r1-A8](04b-parallel-in-time.md#r1-a8-paradiag-a-window-as-shifted-complex-solves-open-re-judge)), windows of two steps ([r5t-R4](04b-parallel-in-time.md#r5t-r4-forward-pipelining-bitwise-or-discard-discarded)) or a coarse solver ([r5t-C3](04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge)); none used an exact sweep. **What the toy leaves out, any of which can kill it:** real BSIM4 with limiting; adaptive steps and rejections, since the grid must be guessed before it is known; ngspice's grid as the oracle; the sweep itself, 2.7 us a step on `tran_post_200`; memory for W factors and device planes; replay, which already removes most work on quiet circuits; device state that commits between steps.
- **Lesson.** "Time is sequential" was accepted from the collection onward. What is sequential is one triangular sweep, a small part of the work.
- **Improve or reopen.** The study's kill line: closed unless the modelled critical path at 16 cores is at least 1.5 times better than plan items 1A, 1B and 1C together on two busy cases with real BSIM4 on the adaptive grid, or a card wins at 1,000 busy transistors by 2 times over 16 cores. Small trap in the toy: its retirement step re-evaluates the devices once more a round and does not count it.
- **Evidence.** toy only (window.log, stress.log). [r5 timeloop 3. The deaths](../sources/r5/timeloop/REPORT.md#3-the-deaths-worth-knowing); [round 2 D. Lower bounds](../sources/lead/RESEARCH-challengers-v2.md#d-lower-bounds-and-how-far-each-stack-is-from-them); [PLAN Not built](../sources/lead/PLAN.md#not-built-and-why). Code: none; example `window_newton.py`, estimate in `solve_cost_model.py`.

**2026-12-22, campaign.** **Classed: `no worse` with ce-publish and the card batch's fix.** As it was built here the window was `worse`: 4.9 times the accuracy limit on `chain_analog`, 3.2 on `opamp_loop`, 7.7 on `tran_post_200`; it passes ngspice's test, but its last updates are less small than ngspice's. The rows of this batch taken before cb7b178 are **void** where they say that it takes other steps: lanes kept a stale step length past a corner (found by the card batch, `strict=1`). With both changes it takes ngspice's grid on all 28 shared cases at widths 8, 16 and 32, 0.002 of the limit at worst, and at 16 on nine unseen circuits. Rounds 2.6 to 7.8x fewer at width 8 and 3.1 to 14.6x at 16, for 1.32 and 1.6 times the systems on average. The fix without ce-publish is still 4.9 times over. [report](../../../research/campaign/evaluations/REPORT.md).

### r5w-sweep Shortening the sweep in time: DISCARDED

**Campaign, 2026-12-22 (batch `card`): on a card it is shortened, by not being done.** The exact sweep of `logic_1k` at width 32 is 113 rounds and 3,513 solves in a row; [cg-couple](08b-gpu-factor-and-solve.md#cg-couple-the-window-solved-at-once-krylov-over-all-steps-small-blocks-as-preconditioner-taken-in-the-core) replaces the solves by 831 applications without levels. On a processor the sweep stays, since there each application costs a pass over the window.

**Settled 2026-12-22 (check): `closed: measured`** by [window 4](../sources/r5/window/REPORT.md#the-sweep-is-the-floor-and-it-cannot-be-cut). Cutting the sweep into pieces of S steps does about as well as a window of S (`sampler_100`, W = 8: 100 rounds whole, 155 at S = 4, 551 at S = 1). There are no few state-carrying unknowns: one step passes on 523 of 523 directions on `logic_1k`. A parallel scan costs 13,000 times one sparse solve at 523 unknowns. Pipelining solves through the elimination tree is closed by argument. What works is **overlapping** the sweep with the next evaluations, now part of [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish). **Still open:** a cheaper solve, by condensing wires ([r5s-S7](02a-formulations.md#r5s-s7-ladder-condensation-open)); the study did not try it. The text below is the state before.


- **What it is.** The W solves of a window are its sequential floor; shorten them by a parallel scan or cyclic reduction, by carrying only the unknowns that hold state, by pipelining the sweep over cores, or by solving only the rows that moved.
- **Reasoning.** No round considered it. A scan multiplies N by N transfer matrices, so it costs N times more a combine: about 100 us at 54 unknowns against 0.2 us a solve (my arithmetic), hopeless unless the state is small. Condensing the linear part ([r5s-S7](02a-formulations.md#r5s-s7-ladder-condensation-open), [cF08](02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge)) takes 1.2 us for solve and test where the lane solve alone takes 2.7, and is the most promising. Pipelining splits a triangular solve into levels, 12 deep on `tran_post_200`.
- **Assumed; does it still hold?** Named by the study's task file as question 3.
- **Improve or reopen.** After the counts: rank of `C` against unknowns on every case, then the condensed sweep.
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates); [r5 timeloop 2.4 R5 and R6](../sources/r5/timeloop/REPORT.md#24-r5-and-r6).

### r5w-pred Better guesses for far steps: DISCARDED

**2026-12-22, campaign.** Prototyped beside `r5w-W`. On `logic_clocked` (ten periods of one stimulus) the waveform of a period ago gives 6.72x fewer rounds than ngspice against the straight line's 6.19: **1.09x, killed** (line: 1.3x). A sweep of the blocks at the far time is worse than the line (3.9), holding the last point too (4.8). **The solution itself as the guess**, the bound on every predictor: 1.30, 1.37, 1.17 and 1.46x at W = 8 on logic, ring, sram and sampler, 1.30, 1.37, 1.19 and 1.80x at W = 16. So a guess can win at most what is lost to moved steps and second iterates, and none of the cheap ones comes near. [report](../../../research/campaign/iterations/REPORT.md).

**Bounded 2026-12-22 (check).** A perfect predictor could save 1.4 to 2.1 times at W = 8, no more; a line or a flat start is within 12% either way ([window 6](../sources/r5/window/REPORT.md#6-convergence-question-5)). Iterates a step grow from 2.4-2.8 to 2.8-4.3 at W = 8 because far steps start across an edge they have not seen, so the prize is at edges. Still never tested.


- **What it is.** Fill the back of a window from the last stimulus period, from a cheap model, or by the wave order, instead of a straight line.
- **Reasoning.** At an edge a line through two points is useless eight steps ahead, which is probably why the gain falls with step size. The previous period ([r5s-D4](03-operating-point-and-newton.md#r5s-d4-prediction-from-one-stimulus-period-ago-open-re-judge)) was tested only one step ahead, where it lost.
- **Assumed; does it still hold?** Part of the running study (question 5).
- **Improve or reopen.** Rounds on a clocked deck with a stored period against the line. Worth keeping above 1.3 times fewer rounds.
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### r5w-order Wave order in time: TAKEN

**2026-12-22, campaign.** **Accuracy disputed on five cases** (batch `combined`, 22 circuits: sleeper, crossing, snap, pulse_train, logic_1k_t50); until that is settled the speeds below are not to be used for a choice. Found so far, not yet confirmed by that batch: its figures are right for what it ran and are reproduced. `ci-relax` ran on its old defaults, which had no class (38.3 on opamp_open, 3.6 on chain_analog, 1.45 on logic_10k); `ci-relax-timed` ran without the fix of the step after a corner (caa4318), which gives the five cases their other step counts. With the settings meant (now the defaults) and the fix, by the same rule on its 23 circuits, `ci-relax` and `ci-relax-packed` are inside the limit on 22, at most 0.998; `ci-relax-timed` refuses six of them for large blocks and is inside on 16 of the other 17. logic_100 stays over in all three, 1.002 to 1.003 on the total: it takes ngspice's 419 steps, within 0.1% of a step of converged ngspice's, but counts no rejection where ngspice counts one, and the rule reads that as another grid. Survived its line: 3.90 sweeps to 1 mV on `logic_100`, no worse than ngspice on every small case at windows of 20 to 200 ps. That run took ngspice's grid as known; `ci-relax` chooses its own steps, with a window of eight that slides, blocks from the channel-connected parts in signal-flow order, and the acceptance test's own rule on every block. Added error, as a share of the limit: 0.03 on logic_10k, 0.02 to 0.04 on the samplers, 0.00 on ring_10k, 0.02 to 0.20 on the extracted `digital_pll`, 0.01 to 0.02 on `caravel_clocking`; logic_100 1.00, as every converged run there. logic_10k is 3,000 blocks of one or two unknowns in 24 levels. An extracted supply mesh must be cut from the blocks (`rail=64`), or one block holds 95% of the circuit; `digital_pll` then needs 59 to 84 sweeps a step and is the open problem. On a card a sweep is 24 dependent launches of small blocks, or one launch when unordered with a Krylov correction (the card batch's form). **Timed twice, one core, same program and bits, alternating with ngspice 45.2 and KLU:** 12.69 against 2.07 s (6.1x, median of three) while a compiler ran beside it, then 11.99 (11.02 to 12.84) against 1.12 s (0.98 to 1.67), 10.7x, median of five, with nothing beside it but two calls to GitHub. The second stands. Its line was 15x, so that program is dead by its line; the method is not. Its loop: solving blocks 35%, evaluating 25%, the truncation bound 18%, gathering and the replay test 18%. **Where it wins and where it loses,** packed program, one core, three interleaved repeats, a turn in which others used 14% of a core: logic_10k 10.5x, tran_chain_1k 9.4x, tran_post_200 4.0x, ring_1k 2.5x, ring_10k 2.4x, sram_1k 1.8x, mesh_600 1.8x, sampler_1k 1.7x, logic_1k 1.3x, logic_1k_rc 1.2x; **caravel_clocking 0.77x, digital_pll 0.27x**; circuits of 100 transistors 0.7 to 1.6x. logic_10k is not typical: ngspice spends 4.3 us a transistor and iteration there, for KLU's factor of large random logic, and 0.7 to 1.8 us everywhere else, while the relaxation takes 0.2 to 2.5 us a transistor and step. It wins what the global factor costs. On digital_pll one slow direction holds a step for 60 sweeps, 0.94 left each time. A jump along it (`mode=1`: one kept vector, the end of the geometric series) over the whole run: 84 to 31 sweeps a step at a window of eight (59 to 29 at the loose setting), 41 to 17 at one step; caravel_clocking 21 to 14. It keeps every small case inside the added-error limit (0.25 at most) and the five larger ones too, 0.015 on digital_pll. Not timed; the packed program does not have it yet, and 2.7x fewer sweeps would leave digital_pll near 0.7x of ngspice. **The packed program** (cells by block, two cards a vector, eight blocks in flight) gives the first one's counts. Two turns: 1.14 against 1.25 s (12.0x and 10.9x, medians of five), 1.20 against 1.27 s (12.0x and 11.3x, medians of nine), repeats up to 60% apart on this host. So packing is worth about 5 to 10%, and both miss 15x. **A bug found by the class run:** both programs took the first step after a source corner ten times too long on five small cases, because the engine took their look-ahead for accepted points. Fixed; every timed case has the same counts with and without the fix. [report](../../../research/campaign/iterations/REPORT.md).

**Bounded 2026-12-22 (check).** As a guess for a window it can save at most 1.4 to 2.1 times at W = 8 ([window 6](../sources/r5/window/REPORT.md#6-convergence-question-5)). Still never tested.


- **What it is.** Relax a window of waveforms gate by gate in signal-flow order: each stage's whole waveform is solved with its input waveform final, then the next stage. Waveform relaxation ([cA11-WR](04b-parallel-in-time.md#ca11-wr-waveform-relaxation-taken)) in the order that [r3-P4](03-operating-point-and-newton.md#r3-p4-wave-order-start-taken) finds. In logic a gate feeds forward through its transconductance and back only through the gate-to-drain capacitance, so one sweep nearly suffices and a second corrects the feedback. All stages at the same depth, and all time steps of independent paths, run at once.
- **Reasoning.** Not proposed as such in any report; the study's task names the wave-order start as a guess for far steps. It joins two results that were judged apart: P4 solves `op_chain_10k` in 2 iterations where ngspice takes 412 and our own ladder 170 on the same length (corrected 2026-12-22: 412 was ngspice's), and relaxation converges in a few sweeps where the coupling passes a storage element or a one-way gate, and stalls (0.857 a sweep) only across a two-way conducting cut.
- **Assumed; does it still hold?** Relaxation was closed for moving the published grid and because its known failure is tight coupling. Neither applies to a **guess** that Newton then checks.
- **Improve or reopen.** On `logic_100` with the toy or `small`'s engine: components of the DC graph as blocks, one 100 ps window, sweeps until 1 mV. Dead over 4 sweeps, or if a pass-gate or SRAM column makes one block of half the circuit.
- **Evidence.** argued from two measured results. [A11 1. Waveform](../sources/collection/analyses/11-relaxation-and-event-driven.md#1-waveform-relaxation-wr); [r3 prelayout P4. SCC](../sources/r3/prelayout/REPORT.md#p4-scc-wave-initialiser); [round 1 B. Win table](../sources/lead/RESEARCH-challengers.md#b-win-table).

### r5t-R4 Forward pipelining, bitwise or discard: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: a pipeline of two steps saves 1.64 to 1.93x of the rounds; the window that generalises it saves 12.7x on logic_10k at 32.

**Settled 2026-12-22 (check): `closed: measured`.** Lanes disagreed (solve: closed: argued; gpu: closed: argued). Timed on rented cores: 0.67 to 0.69x across L3 caches, 1.06 to 1.24x on one. The second is undecided on bare metal, but a window of steps is its general form.

- **What it is.** While an iterate verifies a step, compute the next step's first iterate from it; if the step converges the work is bitwise what the serial loop would have done, otherwise throw it away.
- **Reasoning.** 589 rounds fall to 360 on chains (1.64 times) and 476 to 247 post-layout (1.93); the next step size is known in advance 229 times of 230. Then an iteration fell to 3 to 4 us with replay and the kernel, and on rented cores the toy ran at 1.06 to 1.24 of the serial speed where both threads shared an L3 cache and at 0.67 to 0.69 across caches, which a guest cannot prevent.
- **Assumed; does it still hold?** **Re-judged on larger circuits: still discarded.** At 1,000 busy transistors on 16 cores an iteration costs about 6 us of evaluation plus 1.8 of barriers; two teams of 8 double the first and keep the second, so 1.8 times fewer rounds buy nothing (my arithmetic). On 64 cores it breaks even. A window of W generalises it and beats it, since its second member need not wait for a converged first.
- **Lesson.** A gain in rounds must be priced with the hand-off and against the same cores used inside the iteration.
- **Improve or reopen.** None, unless the window study fails for a reason that a window of two avoids.
- **Evidence.** counts from ngspice's logs; toy timed on rented cores. [r5 timeloop 2.3 R4](../sources/r5/timeloop/REPORT.md#23-r4-forward-pipelining-bitwise-or-discard); [r5 modal-batch Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [PLAN Not built](../sources/lead/PLAN.md#not-built-and-why).

### r3-wavepipe WavePipe: time pipelining: DISCARDED

**2026-12-22, campaign (exact argument, checked).** Backward pipelining shortens the last step so that a multistep formula allows a longer next one. The trapezoid is a one-step formula: its constant is 1/12 whatever the last step was, and Gear's falls from 2/9 to exactly 1/12 at best (`toys/pipelining.py`). The share of steps the error test holds, its line (half): 0 to 28%. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Extra threads compute adjacent time points: backward ones to allow a larger next step, forward ones on speculation.
- **Reasoning.** Published: 1.33 times on 2 threads to 2.26 on 4, on circuits of 8 to 680 unknowns, over serial backward Euler. Its forward half became [r5t-R4](04b-parallel-in-time.md#r5t-r4-forward-pipelining-bitwise-or-discard-discarded). Its backward half buys a larger next step, and 182 of 231 steps already sit at the largest one.
- **Assumed; does it still hold?** The argument against the backward half comes from quiet decks with a 10 ps cap. On a busy deck limited by truncation error it was not checked.
- **Improve or reopen.** The share of steps bound by the error test on the busy set (see [dec-T3](04a-steps-and-skipping.md#dec-t3-trapezoid-and-gear-2-on-ngspices-step-rules-taken)). Dead under half.
- **Evidence.** published; argued on quiet cases. [r3 literature 1.4 Parallel in time](../sources/r3/literature/REPORT.md#14-parallel-in-time); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates).

### r5t-C1 Trying several step sizes at once: DISCARDED

**2026-12-22, campaign, both paths.** Judged for a window on a card, where a second try is more lanes in the same launch. Rejections are 0, 0 and 3 on three circuits of 10,000 transistors. Counting every step that the error test makes shorter than the window assumed, not only the rejected ones, gives the bound in the ledger: 7 to 17% of the rounds. Its price is a second copy of every step behind the try, half a window to a whole one: evaluation and bytes are 11.1 of the 21.5 ms of `logic_10k`, so 26 to 52% more. What does cost a window many rounds is another guess, the step behind a corner: [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish), option `corner`. [counts](../../../research/campaign/paths/logs/known-2.txt).

- **What it is.** Run the truncation test for a few candidate steps in parallel and take the largest that passes.
- **Reasoning.** No quiet case has a rejection to save.
- **Assumed; does it still hold?** On the busy set, with the correct bound, at most 5 rejections in 422 attempts. Holds.
- **Improve or reopen.** None.
- **Evidence.** measured. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3).

### r5t-C3 Parareal: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: closed, counted: it is r3-MGRIT with two levels. On transistors the finest level alone takes about the 60 rounds the whole window takes on logic_100 at W = 64, and the coarse pass adds 110 to 390 in a row. A cheaper coarse model does not help: at one step at a time a round there is launches and waits, not evaluation.

**2026-12-28.** With a coarse run that costs a tenth, reduced or averaged, two sweeps are 2.2 times the work and a fifth of a run in a row: at most 3.1 times on 16 cores before any loss, at an error of a millivolt. The window's bound was 4.7 to 9.6 and it came to 1. Stays closed. [Record](../../../research/parallel/README.md).

- **What it is.** A cheap coarse solver runs through all windows in series, a fine solver refines each window in parallel, and corrections are swept until the ends agree.
- **Reasoning.** On a 30-stage chain with 16 windows every end is within 1.2 mV after 1 or 2 sweeps. It loses because the coarse solver, the same circuit with large steps, takes 174 to 274 Newton iterations against the fine one's 550: at most 1.29 times on 16 cores.
- **Assumed; does it still hold?** The bound is a ratio of iterations, so cheaper evaluations and barriers do not touch it. **It convicts one coarse solver, not the method.** A coarse pass that costs a tenth (a square-law model in lanes, or the wave order with stage delays) was not tried, and the convergence measured is good. The published adjoint case, a linear problem, reached 12 times on 24 windows.
- **Lesson.** "Converges fast and still loses" names the part to replace.
- **Improve or reopen.** Coarse solver = the same netlist with a 5 ns square-law transistor and backward Euler. Dead if it needs over 3 sweeps or if the sweep costs over a tenth of the fine run. A window with an exact sweep is likely the better use of the same cores.
- **Evidence.** measured, toy. [r5 timeloop 3. The deaths](../sources/r5/timeloop/REPORT.md#3-the-deaths-worth-knowing); [r3 literature 1.4 Parallel in time](../sources/r3/literature/REPORT.md#14-parallel-in-time).

### r5t-C4 PFASST and ParaExp: TAKEN (ParaExp, for circuits without a transistor)

**2026-12-22, campaign, both paths.** On a card: taken there: ParaExp with r3-X6 makes a linear run one round of independent complex solves (counted, 24 for 462 in a row); PFASST is closed with r3-MGRIT.

**2026-12-22, campaign (no worse).** ParaExp's split by source and [r3-X6](04b-parallel-in-time.md#r3-x6-rational-one-shot-window-taken-circuits-without-a-transistor)'s one-shot solves are one method: measured there. PFASST is multigrid in time with other smoothers: it has [r3-MGRIT](04b-parallel-in-time.md#r3-mgrit-multigrid-in-time-discarded)'s cycle, whose fine sweeps alone lose to the window. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Parareal with spectral sweeps on several levels; and splitting a linear problem into independent source responses.
- **Reasoning.** The same coarse-cost limit; ParaExp needs linear windows.
- **Assumed; does it still hold?** As [r5t-C3](04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge) for the first. For ParaExp the restriction is structural. Neither was run.
- **Improve or reopen.** ParaExp for a purely linear supply grid with many slow sources, if such a case is added.
- **Evidence.** argued. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates).

### r3-MGRIT Multigrid in time: DISCARDED

**2026-12-22, campaign, both paths.** Beside the counts above, for a card: a cheaper device model does not shorten a coarse round there, because 14 us of the 387 us an iteration takes one step at a time are the evaluation's own chain and the rest are launches and waits (priced). Only fewer coarse steps would. The closing stands. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**2026-12-22, campaign (no worse).** First run on transistors (two levels, full approximation, ngspice's grid). It converges: 2 to 4 cycles reach ngspice's error with intervals of 4 steps, more with 8 and 16, and the ring needs the most. But a cycle integrates every step once or twice, and the coarse solve is another 110 to 390 rounds in a row, which these numbers leave out. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** A hierarchy of coarser time grids corrects the fine one.
- **Reasoning.** No result on a transistor circuit was found in the literature; ESpice closed it with parareal because it moves the published grid.
- **Assumed; does it still hold?** The grid argument is a rule of ESpice's oracle set and does not bind here (brief 6.5). Nothing else is known, so this is a gap, not a result.
- **Improve or reopen.** Behind [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) and [r5t-C3](04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge); a coarse grid across switching edges is the same weakness.
- **Evidence.** argued. [r3 literature 1.4 Parallel in time](../sources/r3/literature/REPORT.md#14-parallel-in-time); [round 1 D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected).

### r1-A8 ParaDiag: a window as shifted complex solves: OPEN: re-judge

**Campaign, 2026-12-22 (batch `card`, second sitting): closed on cards too.** Counted for the unequal steps of real runs, the time matrix closed with a small weight and diagonalised for each window: 733 waits and 154 complex matrices a run on `digital_pll` against 445 with the chain (line 1.5 times and 64 matrices), 614 and 53 on `caravel_clocking`. A shift held within 5 to 40% of the wanted one saves matrices and costs waits (1,056 to 1,157). Two steps coupled at a time do better with real matrices alone: 610 and 528 waits, 12 to 18 matrices. **Reopen** for windows of equal steps. [counts](../../../research/campaign/card/layouts-counts.txt)

**Same day, corrected: open for layouts on a card.** There the whole device-free matrix, coupled in time, is the better preconditioner on `digital_pll`: 445 waits at width 32 against 1,000 for blocks (472 against 410 on `caravel_clocking`); without its coupling in time 1,450 and 1,161. It is constant in time, so where the steps of a window are equal a transform makes its steps independent. Not counted: a window of unequal steps. **Next:** that count, with the matrix batch's thinned inverse (`mx-inverse`) for the shifted matrices. **Kill:** over 1.5 times those waits. [counts](../../../research/campaign/card/chain.txt)

**Campaign, 2026-12-22 (batch `card`): a matrix constant in time does converge as preconditioner of the exact Newton system, and is not needed.** With real BSIM4 its iterations grow slower than the window: 3.9, 7.5, 11.2, 16.1 a round at widths 1, 16, 32, 64 on `logic_1k`. Round 1's 319 passes do not show up here; why its toy needed them was not looked into. In circuits without wires the Fourier transform buys nothing: blocks of two unknowns carry each step's own matrix through time in one thread, in [cg-couple](08b-gpu-factor-and-solve.md#cg-couple-the-window-solved-at-once-krylov-over-all-steps-small-blocks-as-preconditioner-taken-in-the-core).

**Settled 2026-12-22 (check): `closed: measured`.** Pass counts were measured and kill it where a device switches (319 passes against 446 iterations); that it loses on linear windows was argued from one laptop card, so the verdict stays open there.

- **What it is.** Replace the time coupling by a circulant one and the steps' Jacobians by their average; a Fourier transform over time splits the window into independent complex systems, used as the preconditioner of the exact all-at-once Newton.
- **Reasoning.** Passes against sequential iterations on the shared circuit: 2 to 3 against 128 to 1,373 when linear; 18 to 32 against 400 to 1,605 on a mild tone; **319 to 540 against 446 to 1,763 once a transistor cuts off**. It was then declared a loss on every CPU because a GPU lane is 120 times slower than a core and the arithmetic 8 to 32 times larger; round 2 revived it for datacenter cards only and round 3's audit withdrew those figures.
- **Assumed; does it still hold?** Two reasons, and only one survives. **Convergence**: an averaged Jacobian fails when devices switch, at any cost. **Arithmetic**: priced on one GPU lane; 16 cores of 8 lanes are 128 lanes, so for mildly nonlinear analog blocks the count (32 passes of 400 points on 128 lanes, two to four real solves a complex one, against 1,605) comes out 4 to 8 times ahead (my arithmetic). But the exact sweep of [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) converges in far fewer passes, and costs little where a solve is cheap.
- **Lesson.** A verdict for "the hardware" was a verdict for one laptop's card.
- **Improve or reopen.** Its place is the opposite corner from the window's: large linear or mildly nonlinear post-layout blocks where the sweep of solves dominates. Test it there as the preconditioner of the **sweep**, with the steps' own Jacobians kept. Dead over 10 Krylov iterations with 5% of the devices switching.
- **Evidence.** measured counts, toy; speed argued. [round 1 A8](../sources/lead/RESEARCH-challengers.md#a8-paradiag-transient-a-time-window-as-batched-complex-shift-solves); [round 2 A8](../sources/lead/RESEARCH-challengers-v2.md#a8-paradiag-transient-verdict-changed-for-h2-a-conditional-win-still-loses-on-h0-and-h1-superseded-by-b6); [round-3 audit (c) `hardware`](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2).

### r2-B6 Time lanes on a chain-bound factor: DISCARDED

**2026-12-22, campaign (exact).** Its own line, 64 complex lanes under four times one lane, holds by the measured rows (a lane's chain of 43,000 products at 105 ns is 4.5 ms, the arithmetic of 64 complex lanes 0.09 ms). It dies elsewhere: where devices switch the average Jacobian needs hundreds of passes, and where nothing switches [r3-X6](04b-parallel-in-time.md#r3-x6-rational-one-shot-window-taken-circuits-without-a-transistor) has no passes at all. [report](../../../research/campaign/steps/REPORT.md).

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). One batched factor was timed on cards; no window ever ran.

- **What it is.** ParaDiag restricted to a datacenter card and to circuits whose factor is bound by its chain of dependent steps.
- **Reasoning.** First priced at 7 to 57 times; corrected to 1.3 to 12 for linear windows and 0.8 to 7 for mild ones once lanes were priced by bytes. ESpice's own batched refactor on a card showed no free lanes at all: 130 ms at 4 lanes against 0.58 on the host.
- **Assumed; does it still hold?** Weaker still.
- **Improve or reopen.** One batched complex refactor of 64 lanes on a card, lanes adjacent. Dead over 4 times one lane.
- **Evidence.** model. [round 2 B6](../sources/lead/RESEARCH-challengers-v2.md#b6-time-lanes-on-a-chain-bound-factor-supersedes-a8-h2-only); [round-3 audit (c) `hardware`](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2); [build brief 2.6](../sources/lead/circuit-core-build-prompt.md#26-gpu-claims-what-was-measured-on-cards-and-what-is-still-a-model).

### r3-X6 Rational one-shot window: TAKEN (circuits without a transistor)

**2026-12-22, campaign (no worse).** Circuits without a transistor: the whole transient is a sum of ramp responses, one a slope change, and each response is read off a contour of complex solves (Weideman and Trefethen's hyperbola, fitted to a decade of lags). Nothing waits for anything. A line of 200 segments: 24 complex solves at 0.7 mV against ngspice's 462 factors and solves in a row at 2.0 mV; a supply grid with 16 slow loads: 32 factors and 480 solves at 0.1 uV against 878 at 1 uV. **An input that is no line between corners** is replaced by lines: a solve belongs to a source and a pole, never to a corner, so 50 corners take 34 solves and 4,000 take 42, and only scalar weights grow (a 1 GHz sine: 0.18 mV with 200 corners, 9 uV with 1,000; a 20 GHz ring needs 4,000 for 0.2 mV). **Time:** each complex factor and solve was timed on one core of this machine and 16 cores modelled from the parts: 3.46x on `line_2k`, 2.07x on `grid_2k` against a trapezoid that factors once a step length; on one core it loses, 0.57x. It passes its line (2x) by a hair on the grid. [report](../../../research/campaign/steps/REPORT.md).

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Solve counts on source-free toy windows only; the code holds no place for it.

- **What it is.** Cover a linear window by 4 to 5 independent complex solves of a rational approximation to the exponential, instead of 6 to 16 sequential ones.
- **Reasoning.** Counted on windows with no source and no edge, at 1,009 to 1,600 unknowns.
- **Assumed; does it still hold?** Judged for a card. 4 to 5 solves fit 4 to 5 cores; the restriction to source-free linear windows is what limits it.
- **Improve or reopen.** Linear post-layout networks between edges only.
- **Evidence.** measured counts. [r3 crossfield X6](../sources/r3/crossfield/REPORT.md#x6-rational-one-shot-window); [round-3 audit 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims).

### cA11-WR Waveform relaxation: TAKEN

**2026-12-22, campaign.** **Accuracy disputed on five cases** (batch `combined`, 22 circuits: sleeper, crossing, snap, pulse_train, logic_1k_t50); until that is settled the speeds below are not to be used for a choice. Re-judged on transistors: it converges fast exactly where blocks are channel-connected parts taken in signal-flow order and the window is short (eight steps). Unordered sweeps on the same blocks are the card's form. See r5w-order in this file. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Cut the circuit into blocks; each block runs over a whole window with its neighbours' waveforms as known sources; repeat until nothing moves.
- **Reasoning.** Where the cut passes an inductor the error falls 1.7e-1 to 1.1e-5 in 12 sweeps and faster every sweep. Across a junction between two algebraic nodes it falls by 0.857 a sweep, predicted by the loop gain of the cut, and needs 60. ESpice closed it as a default because it moves the grid. Round 1 called it superseded by using the partition as a preconditioner. Round 5 closed the family "for these cases: replay takes the evaluations; what stays is 3 ns a quiet device".
- **Assumed; does it still hold?** **None of the three reasons concerns independence.** Replay reduces work and leaves the chain as it is; relaxation is the one classical method where blocks, and with Jacobi sweeps whole windows, are independent, and each block can take its own steps. MOS gates are the ideal cut: one-way but for a small capacitance. It was never run on a transistor circuit here, in any round.
- **Lesson.** Closed by a mismatch of questions: "does it save evaluations" was answered, "does it free the chain" was not asked.
- **Improve or reopen.** As [r5w-order](04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken): blocks from the DC graph, sweeps against window length on `logic_100`, `ring_100`, `sram_100`. Rings and SRAM columns are where it should fail; that tells how to choose blocks.
- **Evidence.** measured, toy of four unknowns; the rest argued. [A11 1. Waveform](../sources/collection/analyses/11-relaxation-and-event-driven.md#1-waveform-relaxation-wr); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [round 1 D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### cA11-ITA Iterated timing analysis: DISCARDED (its window form was built, and loses to candidate A)

**2026-12-22, campaign, both paths.** It is ci-relax with a window of one step. The window form was built with real BSIM4 and timed, and candidate A (skipping, a held factor, the solver chosen) beats it on every large circuit. What a step at a time could add, stopping early where a gate is quiet, is ce-budget's skipping, which is taken. On a card one step at a time loses 5 times (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Block Gauss-Seidel with Newton to convergence at every time step.
- **Reasoning.** Named by the collection only. The same limits by coupling as waveform relaxation, but no window, so the chain of steps stays.
- **Assumed; does it still hold?** It replaces the factor, now 0.4 to 6 us, which is not the bottleneck.
- **Improve or reopen.** Only for very large circuits with a thick factor.
- **Evidence.** published. [A11 2. Related](../sources/collection/analyses/11-relaxation-and-event-driven.md#2-related-relaxation-schemes).

### cA11-MOTIS Timing simulation with one sweep a step: DISCARDED

**2026-12-22, campaign.** Run at last on BSIM4 (`r5w-order`, `window=0 sweeps=1`): one sweep in signal order and no test is over the accuracy limit on all 20 cases, by up to 487 times (`sampler_100`), 5 times ngspice's total error on `logic_100`, 17 on `ring_100`; two sweeps still fail 19. As the guess for far steps of a window it is worse than a straight line (3.2x fewer rounds against 6.1x). As the first iterate of a step it works: [cA11-MLN](03-operating-point-and-newton.md#ca11-mln-multilevel-newton-taken). [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** One Gauss-Seidel sweep over the nodes each step and no convergence test.
- **Reasoning.** Approximate by design; no error control.
- **Assumed; does it still hold?** Fails on accuracy at any cost. As a cheap coarse pass for [r5t-C3](04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge) or a guess for [r5w-pred](04b-parallel-in-time.md#r5w-pred-better-guesses-for-far-steps-discarded) it might serve.
- **Improve or reopen.** As a predictor only.
- **Evidence.** published. [A11 2. Related](../sources/collection/analyses/11-relaxation-and-event-driven.md#2-related-relaxation-schemes).

### r3-S1 Multirate with a charge ledger: OPEN

- **What it is.** Give quiet rows a large step and re-integrate only the few fast rows; carry the charge the neighbours exchange, and promote a quiet row when that charge moves it past its tolerance. The registered form is [r4-D1](04b-parallel-in-time.md#r4-d1-the-free-leaky-ledger-open): the ledger comes from the fast devices' own stamps, decays with the row's conductance, and a substep that overshoots is redone.
- **Reasoning.** On linear toys 8 to 69 times fewer unknown-solves; on nonlinear logic with an ideal supply 5.4 to 9.2; with a shared resistive rail the saving in evaluations falls to 0.5 to 2.5, because every transistor on a moving rail must be evaluated; a sample-and-hold misses its error bound by 4 to 5 times. LTE-only acceptance is dead: 4 to 80 times the error. Round 5 closed it for the plan's cases, since replay takes the evaluations.
- **Assumed; does it still hold?** Partly. Replay takes the evaluations on a uniform grid but not the solves, the tests or **the steps**: a quiet block still walks the fast block's chain. Under independence it is a different object: partitions with their own steps are partly independent. The rail result is a count and holds.
- **Lesson.** Tuned and judged on the same five circuits, and on ideal rails first. Test on a shared supply from the start.
- **Improve or reopen.** Reopen when `scaling_inverter_chain_256`, `two_timescale_1000` and `mixed_tff_ladder` give 3 times fewer evaluations at under 2 times the error, or as an ingredient of [r5w-order](04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken).
- **Evidence.** measured, toys. [r3 timescales S1. Charge-ledger](../sources/r3/timescales/REPORT.md#s1-charge-ledger-promotion-multirate-new-on-the-fly-promotion-charge-kept-prototypes-b5-iv); [r4 dynamics 2.2 Results](../sources/r4/dynamics/REPORT.md#22-results-ideal-rail); [r4 dynamics 2.5 The supply](../sources/r4/dynamics/REPORT.md#25-the-supply-rail); [r4 dynamics 2.7 S1](../sources/r4/dynamics/REPORT.md#27-s1-hook-not-registration); [round-4 audit 4. Over-reach](../sources/lead/round4-AUDIT.md#4-over-reach); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates).

**2026-12-22, campaign.** Bounded, not settled. Every device was given its own clock (`ce-census`: the steps its own truncation bound asks for, under ngspice's longest step, breakpoints ignored): the most any multirate could save in device-steps is 1.06x on `ring_1k`, 1.13x on `ring_10k`, 1.16x on chains, 1.28x on `sampler_1k`, 1.43x on `sram_1k` and `sram_10k`, 2.10x on `logic_1k`. With the longest step out of the way 2.4x and 6.5x (100 transistors). At ngspice's defaults its reopening line, 3x fewer evaluations, cannot be met; with a coarse print step it could. On a card it is worse than nothing at these sizes: its fast steps are as many dependent rounds as before, and a launch of 10,000 devices costs 36 us and one of a few hundred 34.5 (H100 rows), so work saved there is no time saved. [report](../../../research/campaign/evaluations/REPORT.md).

**2026-12-28, at today's shares.** Were every device at its own step and nothing else needed, at most 52% of the loop on `logic_1k`, 30 on `sram_1k`, 22 on `sampler_1k`, 14 on chains, 6 on `ring_1k`, by the counts of 22 December; on a shared resistive rail the toys had 0.5 to 2.5 times the evaluations. The longest step holds 56% of all steps, so this waits for a run that may take longer ones ([fs-ask](04a-steps-and-skipping.md#fs-ask-an-error-asked-for-found-on-the-first-of-many-runs-open)). *Independent:* blocks between the points where they meet: cores. [fewer-steps](../../../research/fewer-steps/README.md).

### r4-D1 The free leaky ledger: OPEN

- **What it is.** Build the interface charge from currents already computed in the fast solve instead of extra evaluations, let it leak through the row's own conductance, and redo a substep that overshoots three times the tolerance.
- **Reasoning.** Round 3's audit evaluations were 22 to 45% of its total. Without the redo one row of the logic block was wrong by 37.6 mV; without the leak it saved less.
- **Assumed; does it still hold?** As [r3-S1](04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open).
- **Improve or reopen.** As [r3-S1](04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open). Needs each device's terminal currents and charges kept at both ends of a macro step.
- **Evidence.** measured, toys. [r4 dynamics 2.1 D1](../sources/r4/dynamics/REPORT.md#21-d1-the-free-leaky-ledger); [r4 dynamics 2.2 Results](../sources/r4/dynamics/REPORT.md#22-results-ideal-rail).

**2026-12-22, campaign.** The ledger of r3-S1, and bounded with it: at most 1.06 to 2.1x in device-steps at ngspice's defaults, 6.5x at best without its longest step. [report](../../../research/campaign/evaluations/REPORT.md).

### r4-D2 The supply rail as its own block: OPEN

- **What it is.** Rows with very many neighbours are never promoted; they carry one scalar ledger each and quiet devices on them are replayed from stored slopes.
- **Reasoning.** It restores 9.8 times on one case where rail noise stays under the tolerance; with 2 mV of dip it gives 2.2, with more it loses.
- **Assumed; does it still hold?** Holds. Replay does the same job inside a uniform step without a threshold on rail noise, since it corrects each device to first order.
- **Improve or reopen.** A block with its extracted grid. Dead over 10% of rows promoted.
- **Evidence.** measured, one toy case. [r4 dynamics 2.5 The supply](../sources/r4/dynamics/REPORT.md#25-the-supply-rail).

**2026-12-22, campaign.** On a supply mesh with coupled wires vntol wakes 79% of the devices, because every rail point moves by more than 1 uV; ce-budget at 0.03 leaves 45% awake inside the accuracy limit. So most of what a separate rail was for is had without one. As part of a multirate it waits with r3-S1. [report](../../../research/campaign/evaluations/REPORT.md), `logs/rail.txt`.

### r4-D3 Hold known-fast rows in the macro step: OPEN

- **What it is.** Do not solve rows already known to be fast in the large step; hold them at their start value and let the ledger repair it.
- **Reasoning.** 1.2 to 1.7 times over D1 on edge-driven parts; fails on rings (2.4 times the error) and sampling circuits (6.3).
- **Assumed; does it still hold?** Holds: a choice for each part, never a default.
- **Improve or reopen.** With [r3-S1](04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open).
- **Evidence.** measured, toy. [r4 dynamics 2.4 D3](../sources/r4/dynamics/REPORT.md#24-d3-do-not-solve-known-fast-rows-in-the-macro-step).

### r4-D4 Linear followers: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: 2.4 to 7.1 times the error is the method's, the same on any machine, and what it saves is evaluations, 16 to 18% of a card's loop in all (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Let quiet outputs that follow a noisy rail stay linear up to 5 or 25 mV.
- **Reasoning.** 0.02 to 0.63 times single-rate work, that is, slower, at 2.4 to 7.1 times the error.
- **Assumed; does it still hold?** Holds; dynamic rail noise in real designs is tens of millivolts.
- **Improve or reopen.** None.
- **Evidence.** measured, toy. [r4 dynamics 2.5 The supply](../sources/r4/dynamics/REPORT.md#25-the-supply-rail); [r4 dynamics 2.6 What a real rail](../sources/r4/dynamics/REPORT.md#26-what-a-real-rail-means-for-the-class-argued).

### r1-A10 Event-scoped multirate: OPEN

**2026-12-22, campaign (bound).** Census on ngspice's own steps, still = under 1 mV a step in a step an event cut: of the evaluations that replay leaves, a scope could still spare 46% on logic_1k (1.84x), 27% on sram_1k, 21% on logic_100, 6% on sampler_1k, 5% on tran_chain_1k. No dependent step goes: the part the event reaches takes them all. **Card:** evaluations are nearly free there and the rounds stay, so 1.0x. Its line (1.25x at 10,000 transistors) was not run at that size. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** A breakpoint cuts the step only for the parts its signal can reach within one step.
- **Reasoning.** Never measured alone; it became the scope rule inside S1. ESpice estimated 2.2 to 28 times, and its driver failed one oracle by 0.385 V, which round 3 could not reproduce.
- **Assumed; does it still hold?** One global step is one of ESpice's three reasons that events are slow. A supply rail puts every source in every scope.
- **Improve or reopen.** With [r3-S1](04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open).
- **Evidence.** argued. [round 1 A10](../sources/lead/RESEARCH-challengers.md#a10-event-scoped-multirate); [r3 timescales 1. Multirate](../sources/r3/timescales/REPORT.md#1-multirate-on-the-case-that-fails); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice). Code: `src/events/scope.zig`.

**2026-12-28, at today's shares.** Of the loop's instructions evaluation is 45% on `logic_1k`, 61 on `sram_1k`, 72 on `sampler_1k`, 12 on chains, so the scope's 46, 27, 6 and 5% of evaluations are at most 21, 16, 4 and 1% of the loop, before its own cost. *Independent:* the parts an event does not reach, of each other: cores. [fewer-steps](../../../research/fewer-steps/README.md).

### r3-S1fix Two fixes that failed: an L-stable macro step, and correction without promotion: DISCARDED

- **What it is.** Take the large step with backward Euler or TR-BDF2; or apply the ledger's correction without moving the row into the fast set.
- **Reasoning.** The error sits at the interface, not in the method's stability: TR-BDF2 failed like the trapezoid, 31.7 against 33.7 times. Correcting without promotion gives 9 to 150 times the error on diffusive coupling.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None.
- **Evidence.** measured, toy. [r3 timescales 1. Multirate](../sources/r3/timescales/REPORT.md#1-multirate-on-the-case-that-fails); [r3 timescales 7. Killed](../sources/r3/timescales/REPORT.md#7-killed-or-refuted-here).

### cA08-ms Multiple shooting: TAKEN

**2026-12-22, campaign (no worse).** All steps of a period linearised at once, one exact sweep that closes the period, from one warm-up period: 4 rounds on an operational amplifier, 14 on clocked logic of 98 transistors, 22 on the sampling block, for 200 steps, to the same orbit within 8 uV. Shooting needs 2, 19 and 6 periods of step after step. Line: 4x from the same start; measured 200 to 760x. **Corrected the same day:** both start behind a warm-up of ngspice's own steps, which those figures leave out (847, 281 and 3,130 rounds). With it the whole answer takes 851, 295 and 3,152 rounds for shooting's 1,651, 10,919 and 8,008: 1.9, 37 and 2.5x. What is left in a row is the warm-up, so its gain is large only where shooting needs many periods, until the warm-up runs in a window too. **Card:** the best parallel-in-time case we have, 200 steps x devices a launch and 4 to 22 launches; the sweep of solves stays in a row and belongs to the host or to a cyclic reduction. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Cut a period, or any interval, into segments with unknown start states, integrate all segments in parallel, and solve for the starts together.
- **Reasoning.** The collection names it as what "restores parallelism in time at the cost of a larger Newton system". No round tried or refused it, and it is missing from every ledger before this one.
- **Assumed; does it still hold?** It is the classical ancestor of [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish): a window is multiple shooting with segments of one step and an exact sweep in place of the larger system. For **periodic** problems it has no wasted guess, since the period closes on itself, and the grid is fixed, so the window's hardest problem (an unknown grid) is absent.
- **Improve or reopen.** Shooting on `periodic/flow.zig`'s fixed grid with all steps of the period iterated together. If the window works anywhere it works here first. Dead under 4 times fewer rounds on a driven amplifier.
- **Evidence.** published; not tried here. [A08 7. Complexity](../sources/collection/analyses/08-shooting-pss-and-oscillators.md#7-complexity); [collection complexity 2.3 Analyses](../sources/collection/complexity/01-cpu-and-gpu-complexity.md#23-analyses-on-a-gpu).

### stage-par The stages of a step in parallel: DISCARDED

- **What.** Radau with its stages made independent by a change of basis, peer methods, parallel iterated Runge-Kutta methods: high order, so few steps, and a step's stages on cores.
- **Counted, 28 December 2026.** Whatever the order, no step is longer than the deck's longest and every corner of a source ends one: 200 steps on `logic_1k`, 1,000 on `digital_pll_use`, two rounds each at least. That is 400 and 2,000 rounds where a window of 16 and of 12 has 124 and 326. The 66 corners of `logic_1k` alone are 132.
- **Independent:** three to five stages, on as many cores or lanes: too few to pay for the rounds. **On a card.** The same count.
- **Reopen.** Runs without a longest step and with few corners, at an error far under ngspice's: there c-ros3p, three solves on one factor, is the rival. [Record](../../../research/parallel/README.md).
