# Verdicts: the comparison with ngspice

### NG-Kernel ngspice's own BSIM4 cost as our ceiling: TAKEN

- **What it is.** Compare each evaluation with the C model's time on the same host.
- **Reasoning.** ngspice's C BSIM4 is the natural limit to compare with: same equations, same machine, 466 to 512 ns at DC and 577 to 695 in a transient, stamps included. VerA's took 951 to 1,155 and 722 to 935 without stamps. Our own bench compared the core with its own calibrated rate and reported "at its ceiling, change the algorithm" at 1.40x.
- **What it assumed.** That a rate measured on our own code is a ceiling. It is only a record of today.
- **Lesson.** A ceiling must come from somewhere else: a hand count, another program or a stripped prototype. With the right one, the next step (compile the model differently) would have been named before any other work on evaluation.
- **What would improve or reopen it.** Put 76 ns (prototype, 8 wide) in the machine file as `evaluate`'s ceiling.
- **Evidence.** Found VerA's evaluation 1.5 to 2.5x dearer than C while the bench called it "at its ceiling". Best number: ngspice 466 to 695 ns with stamps, core 722 to 1,155 without (measured). [vs-ngspice, 3. Where it loses](../../../research/vs-ngspice/REPORT.md#3-where-it-loses-and-why), [vs-ngspice tables](../../../research/vs-ngspice/logs/tables.md). Code: `research/vs-ngspice/`.

### NG-Count Count parity before time parity: TAKEN

- **What it is.** Same accepted points, rejections and iterations as ngspice on every case, then compare time.
- **Reasoning.** Two simulators that take the same steps and iterations differ only in cost, so a time ratio means something. Count differences then point at causes: 822 evaluations against 589 was one more per accepted step; 25 rejections against 5 was a bound on the wrong charge.
- **Lesson.** Log both programs' decision at every attempt when counts differ. One table of 142 attempts settled what tuning a factor could not.
- **What would improve or reopen it.** Keep "ngspice's counts, or more by the known limiter iterations" as the gate (SC4).
- **Evidence.** Counts found the extra evaluation at acceptance and the row-sum step bound; times had shown neither. Best number: 1,184 of 1,260 step bounds within 0.1% (core). [vs-ngspice, 8. The step bounded](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3). Code: `compare.py`.

### NG-Busy Busy and shuffled cases: TAKEN

- **What it is.** Rings, random logic, SRAM, samplers at 100, 1k, 10k transistors, and circuits declared in random order.
- **Reasoning.** In the 13 first cases a pulse walks down a chain and most transistors stand still: 88% of a chain's nodes moved under 1 mV in round 4's decks. Skipping looks 200 times better there than on logic, and a wrong step bound agrees by luck. The busy set (rings, eight-clock random logic, SRAM, samplers) keeps most transistors moving; the shuffled ones caught an ordering that depended on node numbers.
- **Lesson.** Round 4 wrote "replace the bench card before ranking bypass or multirate"; the ranking went on for a round without it.
- **What would improve or reopen it.** A second card family and a real extracted block are still missing (R4-Card).
- **Evidence.** The 13 quiet cases agree with ngspice for reasons that fail on busy ones. Best number: 24% more iterations found on `logic_10k` (core at debfe13). [vs-ngspice, 7. The busy set](../../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0). Code: `research/vs-ngspice/`.

### NG-OMP Stock ngspice with OpenMP as the opponent: TAKEN

- **What it is.** Ngspice threads its BSIM4 loads.
- **Reasoning.** The first comparison used ngspice with one thread. The owner's target is stock ngspice, whose OpenMP threads the BSIM4 loads: at 16 threads 1.5x on 200 transistors, 3.6x on 10,000. Against it the core won 3x on 2 of 13 cases, not 5.
- **Lesson.** Name the opponent, its build flags and its thread count before the first ratio.
- **What would improve or reopen it.** Rerun at PLAN step 6 on 16 and 32 real cores, both sets.
- **Evidence.** 1.5 to 3.6x faster at 16 threads on BSIM4-heavy cases, nothing on AC or the mesh. Best number: 4.8x at 32 threads on `tran_chain_10k` (measured). [multicore, 4. Stock ngspice](../../../research/multicore/REPORT.md#4-stock-ngspice-with-openmp). Code: `research/multicore/`.

### NG-Batch One parallel run over all devices, not one a batch: TAKEN

- **What it is.** A device batch is one card and one polarity. The core forks and joins its threads once or twice per batch, and a circuit has tens to thousands of batches an iteration.
- **Reasoning.** At 11 to 29 us a fork, a batch of 161 devices (157 us of work) splits badly over 16 workers and one of 39 not at all. The evaluation kernel itself scales 24 to 30x at 32 threads on a million instances, so the loss is in how work is handed out: 1.0x on `tran_chain_100`, 2.4x on 1k, 8.1x on 10k.
- **What it assumed.** 1 us evaluations. At 76 ns the same batch is 12 us of work, so one fork a batch would never pay again.
- **Lesson.** The estimate of 10 to 14x (FIDELITY W1) rested on "evaluation is compute-bound", which is true and beside the point.
- **What would improve or reopen it.** PLAN 1B: one region an analysis, devices owned by workers across batches.
- **Evidence.** 51,652 evaluate calls of 161 devices on `tran_chain_10k`, each one or two forks and joins of 11 to 29 us. Best number: evaluation scales 8x at 16 workers where the kernel alone scales 24 to 30x at 32 (measured). [multicore, 3. The core as built](../../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2), [multicore, 6. The pool](../../../research/multicore/REPORT.md#6-the-pool). Code: `src/device/assembly/`; PLAN 1B.

**2026-12-22, campaign.** Counted on the lists of real runs with r5t-R1, 16 workers, spinning barrier of 0.92 us: one region for all cards against one a card takes the evaluation from 1.73, 4.73, 7.34, 14.65 and 9.27 ms to 0.87, 3.75, 6.85, 12.48 and 4.86 on `tran_chain_10k`, `logic_10k`, `ring_10k`, `sram_10k` and `logic_1k`. With a pool that sleeps (20 us) 20 to 97 ms become 9 to 27. The fewer devices are awake the more it matters. On a card the same rule holds with a larger price: a launch a card of the circuit is a dependent 2.1 us each, 2 to 8 of them a round. [report](../../../research/campaign/evaluations/REPORT.md), `batches.py`.

### NG-Wave One evaluation call a wave: TAKEN

- **What it is.** P4 calls the model for each component of a wave apart.
- **Reasoning.** In the wave start an evaluation costs 1,546 to 1,753 ns against 951 to 1,155 on the ladder: two devices a call pay the call's fixed cost. Calling once a wave needs the pass to gather all blocks of a wave first, solve them after. FIDELITY listed it as W7 (x0.62); PLAN replaced it silently with the memo, which helps repeated stages only.
- **Lesson.** An item left the work list without a line saying why.
- **What would improve or reopen it.** With an 8-wide kernel the loss is larger (2 devices fill a quarter of a vector). Measure on `logic_10k`'s start after 1A. Kill under 1.3x of the start's time.
- **Evidence.** 1,546 ns an evaluation in the pass against 951 on the ladder; FIDELITY W7 asked for it, PLAN does not carry it. Best number: x0.62 a wave evaluation (argued from the two rates). [FIDELITY, 3. Ordered work list](../sources/lead/FIDELITY.md#3-ordered-work-list), [vs-ngspice tables](../../../research/vs-ngspice/logs/tables.md). Code: `src/analysis/operating_point/waves.zig`.

**2026-12-22, campaign (machine).** Take. X0.52 to 0.58 on lists of 8 (timed). The same work item as W7 with r5-eval-K2. [report](../../../research/campaign/machine/REPORT.md)

### NG-Par Wave blocks on several cores: DISCARDED

- **What it is.** The wave order lists blocks whose inputs are known. Inside one wave they are independent, which is the parallelism the owner asks for.
- **Reasoning.** No source tested it. On chains a wave is one block, so the bench could not show it; 10,000 transistors of random logic in, say, 20 levels are 250 gates a level.
- **What it assumed.** The fork cost of 11 to 29 us, which would eat it. At 0.9 us it would not.
- **What would improve or reopen it.** Count blocks a wave on the three `logic_*` and `sram_*` cases first (cheap, no timing). Kill if the median is under 8.
- **Evidence.** No source times it; chains have one block a wave, random logic many. Best number: no number. [vs-ngspice tables](../../../research/vs-ngspice/logs/tables.md). Code: missing.

**2026-12-22, campaign.** Counted (`blocks.py`): 125 blocks a wave on `logic_10k` (7.66x on 8 cores), 45 on `sram_10k` (6.50x), 37 on `sampler_1k`, 1 on every chain and on a grid. It passes its own line. But the whole pass is 4.2 ms on one core at 10,000 transistors, and the memo (r5s-S4), which is built, leaves 36 of 10,444 devices of `logic_10k` to solve, 392 of 10,216 of `sram_10k` and 4 of the chain's 10,000: there is nothing left to hand out. [report](../../../research/campaign/evaluations/REPORT.md).

### NG-ParNg ngspice's tolerance-keyed bypass: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: 46% skipped saves at most 7 to 8% of the loop, and 43% more iterations are 43% more dependent rounds. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Skip a device whose voltages and currents moved under reltol and vntol.
- **Reasoning.** ngspice reuses a device's old currents and slopes when its voltages and currents moved little, never on the predicted first iterate (half of all evaluations). It bought 8 to 15% before layout and nothing certain after, and cost up to 43% more iterations on a large SRAM, because old currents at a new voltage are a first-order error that Newton must repair.
- **Lesson.** The predicted first iterate is where the skipping should happen: on a quiet device it is already right.
- **What would improve or reopen it.** First-order replay (PLAN 1C) is this idea with the slope kept and the first iterate allowed.
- **Evidence.** Off by default; skips 15 to 32% at 1k, buys 8 to 15% of the time, adds 0 to 15% iterations. Best number: 46% skipped, 43% more iterations on `sram_10k` (measured on ngspice). [r4 oracle, 3.5](../sources/r4/oracle/REPORT.md#35-bypass), [r4 audit, 1. Rerun](../sources/r4/audit/AUDIT.md#1-rerun). Code: none.

### NG-Equal Two equal steps before a corner: TAKEN

- **What it is.** When a step does not reach the next breakpoint but would leave less than nine tenths of itself, ngspice takes half of what is left, since release 46 (`dctran.c`: `time + 1.9 * delta > break`). An edge of 20 ps goes 1 2 4 6.5 6.5 and not 1 2 4 8 5.
- **Reasoning.** The trapezoid's error goes with the cube of the step, so 8 and 5 make 637 where 6.5 twice makes 549, and the long step falls where the ramp has just turned the gates on. The measured gain is larger than those two numbers say; why was not looked into.
- **Result.** By 60 pairs in the testbed, ngspice's plain algorithm with and without it: 0.84 of the rms error on the geometric mean of 57 cases. The 44 driven ones 0.82 (logic 0.52 to 0.97, SRAM 0.60 to 0.73, meshes and chains 0.90 to 1.00, four up to 1.035). `ring_100`, `ring_1k` and `ring_10k` 0.45, but the ten other oscillators 1.11: `w_ring_0v9` 1.85, `v_ring_0v8` 1.82, `v_ring_long` 1.28, `u_ring_600` 1.15. The worst error of `w_logic_wires_1v0` 1.80. Time in the core 1.003 on one worker, 1.001 on four; `logic_10k` 1.04.
- **In the core**, by 60 pairs, rms and worst: `ring_100` 0.45, 0.47; `logic_1k` 0.64, 0.57; `sram_1k` 0.64, 0.66; `mesh_600` 0.94, 0.94; `digital_pll` 0.80, 1.00; `w_logic_wires_1v0` 0.92, 1.37; `w_ring_0v9` 1.83, 1.52; `v_ring_0v8` 1.74, 1.26. Each is then within 1% of 47's own error ([pairs-core.txt](../../../research/vs-ngspice/logs/release-47/pairs-core.txt)).
- **Why rings differ.** Not looked into. A guess: a free oscillator keeps the phase error its start gives it, so the sign of that error decides.
- **The first report was wrong.** One run each on 19 decks read 0.70 and none worse. The only rings there were `ring_100`, `ring_1k` and `ring_10k`, which answer alike. *Do:* before "none worse", run circuits the change was not found on.
- **Where not.** On a fixed grid the steps are the user's. The periodic suite extrapolates from 400 and 800 equal steps and fell at once when two of them were not.
- **How it was found.** The `rivals` helper read ngspice's head and undid the rule alone in a build of it: the old digits came back.
- **The runs that found it** (rivals, 23 December 2026, one run a circuit, against 45.2): head 5314f238 has 0.45 to 0.70 of the rms error on eleven switching circuits and 0.80 to 1.01 on nine others, at 0.99 to 1.05 times the points. On five of them a build of head without this rule gave 45.2's points, iterations and error to every digit printed; one without the test of the devices' currents gave head's ([equaliser.txt](../../../research/rivals/logs/equaliser.txt)).
- **Lesson.** An oracle ages. We matched 45.2 step by step for weeks while the current release took other steps. *Do:* read the rival's changes when it makes a release.
- **On a card.** The same steps, the same launches.
- **Best number.** 0.84 of the rms error over 57 cases (measured, testbed). **Where:** `src/base/events/breakpoints.zig`; [pairs.txt](../../../research/vs-ngspice/logs/release-47/pairs.txt), [decks.txt](../../../research/vs-ngspice/logs/release-47/decks.txt), [cost.txt](../../../research/vs-ngspice/logs/release-47/cost.txt).

### NG-Currents Newton goes on until every device's own current has settled: DISCARDED

- **What it is.** Each ngspice model compares its new current with what its last linear model foretold, and flags itself when they part by more than the tolerance. `NIconvTest` looked at a return value that was always "fine"; since release 47 (0638aaa16) it looks at the flag.
- **What it does.** On `ring_100`, `logic_100`, `sram_100`, `logic_1k` and `sram_1k`, all BSIM4, nothing: the head with the test undone has the same iterations (`rivals`' builds). On a chain of level 1 MOS 942 iterations for 940, and a step 0.07 ps shorter.
- **Tried on 31 December 2026** (a build with the test in every iteration, `foretold.zig`), on the decks where it would matter, junctions beside more than 26 V. 1.67 times the instructions on 415 drawn converters, one swing three times what it should be; of 100 coils let go into a zener or a rectifier 6 stop and 7 are wrong where ngspice is right. The balance of the rows, asked of the point that would be accepted, gets them all for 1.03 (DECISIONS T23). The test asks whether the last step was foretold, and an exponential on its way comes down by steps that are; the balance asks whether the point stands.
- **In the core.** Not there, so that chain's points are a known gap (`settled_device_currents`); its count of points, its rejections and its capped values still hold.
- **Against a false operating point.** Weighed for the -330 kV of [C12-balance](03-operating-point-and-newton.md#c12-balance-balance-of-currents-at-an-accepted-operating-point-taken) and not taken for it: a balance of the currents once at the end also sees a wrong matrix, and an iteration pays nothing. Not tried on that circuit.
- **What would reopen it.** A deck where the rows balance and a device's own current is still off.
- **On a card.** One reduction more over the devices, in the launch that evaluates them.
- **Best number.** 2 of 940 iterations (measured on ngspice). **Where:** none.

### NG-FirstPrint ngspice's corner at the first print step: TAKEN

- **What it is.** With `uic` ngspice sets a breakpoint at the print step (`dctran.c`: "to reduce ringing of current in devices"), so a run from given values has a short step there and some points more. The core had none until 23 December.
- **What it costs.** `pll_1k`, a PLL in transistors: 463 mV rms where ngspice 47 has 14.66. With a source on an idle node that has its one corner there: 14.65. `ring_pss_1k` 69.0 mV, 65.9 with it, ngspice 66.2. `lc_vco` and `crystal_oscillator` do not care.
- **Built** (DECISIONS SC14), on ngspice's own grid alone: `pll_1k` 1.000 of 47's error, the four layouts at its points, rejections and iterations to the last one, 93 circuits from an operating point at the same bits.
- **What it does not show.** `pll_1k` stands on an edge: at longest steps of 0.18 to 0.35 of ngspice's it falls to the other path with the corner as well. The corner makes the core take ngspice's path, not a better one.
- **Lesson.** The difference was known and written down as three points more. *Do:* give a named difference its price on a circuit that remembers its start.
- **On a card.** The host chooses the step.
- **Best number.** 463 to 14.66 mV rms (measured in core). **Where:** `tran.Params.corner` in `src/analysis/tran.zig`; [given-values.txt](../../../research/kinds/logs/given-values.txt), [first-print-corner.txt](../../../research/kinds/logs/first-print-corner.txt).

### NG-Trtol `trtol` as the knob for less error: DISCARDED

**2027-01-01: the ground was too narrow.** On 375 circuits as people type them the test does hold the steps, and `trtol=1` leaves 0.42, 0.21 and 0.35 of the error. What came of it is [sh-own](04a-steps-and-skipping.md#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken); `trtol` stays the way to ask for ngspice's own steps.

- **What it is.** SC5 told a user who wants a more careful grid to lower `trtol`. The ground was a table of ngspice's runs on logic, SRAM, samplers and one family of rings.
- **What it gives, on 80 circuits of nine kinds.** `trtol=1` leaves 0.76 of the rms error for 1.16 of the iterations on the mean, but 0.93 to 1.02 on logic, amplifiers, resonators and layouts. SRAM keeps 0.15 to 0.39, power circuits 0.29.
- **What works everywhere.** The longest step at a half: 0.40 for 1.56, between 0.29 and 0.61 in every kind.
- **Reasoning.** `trtol` moves the truncation bound. Where nearly every step stands at the longest length there is nothing to move.
- **Where it is right.** Where truncation holds the step it is the cheaper of the two, 0.89 of the iterations at the same error on the mean, 0.6 to 0.9 on SRAM.
- **On a card.** The same steps.
- **Best number.** 0.15 of the rms error on `sram_10k` (measured in core). **Where:** [knobs.txt](../../../research/kinds/logs/knobs.txt).

### NG-Restart Keep the order and step after an edge: DISCARDED

**2026-12-22, campaign (worse).** Reopened under the trapezoid, which may cross a corner at second order. The restart is worth its steps: it is what keeps ngspice accurate behind an edge. See [c-corner](04a-steps-and-skipping.md#c-corner-through-a-corner-without-a-restart-discarded). [report](../../../research/campaign/steps/REPORT.md).

**2026-12-22, campaign, both paths.** On a card: closed, counted: 0.96 to 1.36x fewer steps and up to 8% more iterations are the same counts on any machine; no round is saved beside them.

- **What it is.** Ngspice drops to order 1 and a tenth of the step at each of the 104 corners of a 52-edge pulse.
- **Reasoning.** On a pulse train ngspice spends about 5.6 steps at every corner because it falls to order 1 and a tenth of the step. A self-starting method (one TR-BDF2 step after a corner, trapezoid elsewhere) was tried in round 2 and gave 0.96 to 1.36x fewer steps and up to 8% more iterations, so the starter alone is not the gain.
- **What it assumed.** One circuit of four unknowns, equal error estimators, 52 edges.
- **Lesson.** The full TR-BDF2 gains (1.5 to 1.9x fewer steps in the core) and the starter does not, so what helps is not restarting the step size, more than the order.
- **What would improve or reopen it.** See D-T10. Its rule after an edge (`min(saved, step_max)`, no cut) could be tried under the trapezoid at fixed error; no source did. It leaves ngspice's grid.
- **Evidence.** Gear and trapezoid take the same 584 points: the restart sets the count, not the formula; a TR-BDF2 step after each edge gave 0.96 to 1.36x fewer steps in a prototype. Best number: about 5.6 steps a corner (measured). [r4 oracle, 4.2](../sources/r4/oracle/REPORT.md#42-steps-on-a-pulse-edge-deck-for-b5), [round 2, A9](../sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy). Code: none.

### NG-Cap Oracle fixtures without a step cap: TAKEN

- **What it is.** Judge against a fine reference, not against default ngspice.
- **Reasoning.** Default ngspice is itself 2 to 100 mV from the true waveform, so agreeing with it proves the rules, not the answer. Each fixture has a tolerance with its reason, and busy cases are judged against 1 ps steps at a tenth of the tolerances.
- **Lesson.** Round 4's fixtures looked good to 1 to 3 mV only because their decks capped the step at 2 ps.
- **What would improve or reopen it.** None.
- **Evidence.** Lifting a 2 ps cap moved ngspice's own waveform by 105 mV; tight tolerances abort on the extracted SRAM. Best number: 1.94 mV default, 0.157 mV at 1e-6 against the exact answer (measured). [r4 oracle, 5. Oracle fixtures](../sources/r4/oracle/REPORT.md#5-oracle-fixtures), [vs-ngspice, 7. The busy set](../../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0). Code: `research/vs-ngspice/reference.py`.

### NG-OSDI ngspice through OSDI as the oracle: TAKEN

- **What it is.** The same Verilog-A in ngspice.
- **Reasoning.** ngspice running our own Verilog-A checks the mapping, not the physics, and past 1,000 transistors it fails (a node at 1.3e39 V reported as complete). ngspice's C BSIM4 is the independent check. PSP103 has only the OSDI one.
- **What would improve or reopen it.** A second route for PSP103 is missing: compare with another simulator, or with its published test values.
- **Evidence.** Good for small operating points; at 1,000 transistors it returns 1.3e39 V and transients abort. Best number: 27x slower than the C model (measured). [vs-ngspice, 4. Like for like](../../../research/vs-ngspice/REPORT.md#4-like-for-like-size-and-what-is-not-comparable), [DECISIONS M11](../../DECISIONS.md#the-production-models). Code: `tests/fixtures/models/`.

**2026-12-22, campaign (machine).** Take. Stays an oracle for small operating points only. With truth.py the reference is a refined run, so it proves our model's mapping and nothing else. [report](../../../research/campaign/machine/REPORT.md)

### R4-Card More than one transistor card in every comparison: TAKEN

- **What it is.** A second BSIM4 card, a foundry-like one.
- **Reasoning.** Round 4 found its BSIM4 card so slow that 47 to 88% of nodes moved under 1 mV, and asked for another before ranking anything that skips work. The busy set fixed the circuits and kept the card family.
- **What it assumed.** One card at 100 nm lengths, one default PSP103.
- **Lesson.** The kernels are made per card shape, so the shape we test is the only one known to be fast.
- **What would improve or reopen it.** Add one more public BSIM4 card with other switches on (resistance modes, gate current). Compare kernel time, columns and skip rate. Branch `vera` already converts a 45 nm predictive card.
- **Evidence.** Round 4 said to do it "before ranking bypass or multirate"; its card's gates hardly switch. Best number: evidence, not speed. [build brief, 6. Open decisions](../sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it), [r4 oracle, 2. Decks](../sources/r4/oracle/REPORT.md#2-decks). Code: missing.

**2026-12-22, campaign (machine).** Take. Every ranking of ideas that skip work rests on one card family whose gates hardly switch. The kernel for the 45 nm card is built already, so a second card costs two decks: `logic_1k` and `sram_1k` on ptm45hp. Its other kernel shape would also have shown that a kernel without a row in the machine file is priced at nothing. [report](../../../research/campaign/machine/REPORT.md)

### NG-Coverage Circuits of every category against ngspice: TAKEN

**2026-12-24, on becf724b against ngspice 47, Zen 2** ([table](../../../research/coverage/table.tsv), [how it is made](../../../research/coverage/README.md)).

- **What it is.** 10 axes of what a user can bring, 38 pairs of them that send the core down another path, each with the line of `src/` that decides it, and 146 circuits to fill them. 21 are held out and tune nothing.
- **What it found.** 135 of 162 rows finish in both programs. With BSIM4: 79 rows, ngspice's time over ours 5.2 in the middle on one core, none lost. Without it: 56 rows, 0.94, 31 lost. Gummel-Poon 0.67, level 1 0.62, level 2 0.74, level 3 0.82. 15 rows were wrong and said `complete`, 10 stop where ngspice finishes, 10 are refused.
- **Reasoning.** The models that lose have no kernel and are evaluated by the general path; the wrong rows were mostly defaults of model files (a bipolar's `areab`, a level 2 transistor's `nrd`) and sweeps over a hysteresis, not the solver.
- **What it assumed.** That a careful ngspice run is the truth. It is not for bipolars of an area over 1 (47 multiplies the base-collector current by the area twice), nor for a circuit whose latches start undecided: two PLLs looked 25 times worse than ngspice until their decks gave each latch a side.
- **What would improve or reopen it.** A new engine: the table is dated and names its commit, and only the core's side has to run again.

### bare-clock Runs of milliseconds timed bare: TAKEN

- **What it is.** `final.py` times `taskset`, Python's `subprocess` and the program together, after it has copied 310 MB, which empties the caches. That is 1.25 ms on each side, a third of our smallest run.
- **What it changes.** Of 81 circuits under 3 times 4 are over it when timed bare. A constant on both sides pulls every small ratio towards 1, so no gain at the start can be seen through it: with all of the start gone and the loops at a third 36 pass bare and 8 in that harness.
- **Built, 28 December 2026:** `final.bare`. Counted in turns: `taskset` and the subprocess 0.5 ms by the least and 1.1 to 1.3 by the median on a busy machine, the caches emptied by the copy 0.4 to 0.5 more. The copy stays, for one file keeps its pages, lucky or not; the program is started once, untimed, before each run. A thread that waited for the limit cost 0.1 ms and is an alarm now. The page names the clock its record was taken by.
- **It is no trick.** The time stays that of a whole process from its start to its end, on both sides; what goes is the harness's own.
- **Evidence.** [small](../../../research/small/README.md), `harness.py`.
