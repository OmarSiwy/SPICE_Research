# Verdicts: the builders' choices in devices and models

### D-D7 Hooks declared with no caller (`crossing`, `region`, `q_unlatched`, `min_response_delay`, `breakpoint`): DISCARDED

**26 December 2026: gone from the contract** ([DECISIONS D7](../../DECISIONS.md)): no caller came. What follows stands for whoever brings one.

**2026-12-22, campaign (interface).** Two of the hooks have a measured use: a named crossing and a declared delay together remove every refused step at a digital boundary and one run in three of the digital side; without the declared delay the crossing alone costs more than the incumbent. The case that would call them exists now: 16 and 64 behavioural flip-flops on a BSIM4 clock tree ([r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs)). Worth a contract entry for correctness and for windows, not for speed: iterations fall by 1 to 3%. Card and CPU alike. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Device-side crossings, region id, latch-free charge and response delay exist in the contract only.
- **Reasoning.** Seven optional hooks are declared, checked for presence and called by nobody. Two matter: `crossing` (a device names the voltage at which it changes, so the loop need not be told by hand) and `min_response_delay` (a digital block promises not to answer sooner, so its events can be looked ahead).
- **What would improve or reopen it.** Mixed-signal work of PLAN step 5. `region` is dead: sorting by region was closed.
- **Evidence.** Checked for presence and kind; nothing calls them. Best number: no number. [DECISIONS D7](../../DECISIONS.md#devices). Code: `src/device/model/contract.zig`.

### D-D8 VerA's lead protocol for wide models: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: the protocol steers lanes through branches; a card's kernel without branches is about 30 times faster than ESpice's with them.

- **What it is.** A per-point decision taken by lanes together so `batch_lead` models run at width over 1.
- **Reasoning.** A model with branches decides for the first unfinished point and others follow or run again. Unsorted BSIM4 took 2.7 to 3.7 runs a batch, slower than scalar. The straight-line kernel computes both sides and selects.
- **What it assumed.** Taking both sides was thought too dear. Measured, it is 12 times faster than the scalar model.
- **Lesson.** The whole width discussion of rounds 3 and 4 took VerA's code shape as given.
- **What would improve or reopen it.** A model whose rare side costs more than everything else.
- **Evidence.** Replaced by the straight-line kernels, which have no per-point decision. Best number: no number. [DECISIONS D8](../../DECISIONS.md#devices), [DECISIONS ML2](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: none; PLAN 1A instead.

**2026-12-22, campaign (machine).** Discard. Processor: closed, measured: the straight-line kernel replaced it, 86 to 91 ns in the core against 900. Card: closed, measured: straight-line BSIM4 takes 0.555 ns an instance on an H100, ESpice's branching kernel about 15. [report](../../../research/campaign/machine/REPORT.md)

### D-D11 Slot map kept in the circuit: DISCARDED

**2026-12-22, campaign, both paths.** On a card: changes no cost: where a table of slots is stored.

- **What it is.** Store pattern and slot map with the circuit (build brief 4.2).
- **Reasoning.** The slot map depends on which rows a formulation gives a device's terminals, so it belongs to the technique.
- **What would improve or reopen it.** None.
- **Evidence.** Depends on the technique's unknowns. Best number: no number. [DECISIONS D11](../../DECISIONS.md#devices). Code: `src/device/technique/`.

**2026-12-22, campaign (machine).** Discard.  [report](../../../research/campaign/machine/REPORT.md)

### D-D13 Ground as one more entry held at zero: TAKEN

- **What it is.** The gather never tests for ground.
- **Reasoning.** One zero entry stands for ground, so gathering needs no test; writes to ground are dropped by the map.
- **What would improve or reopen it.** None.
- **Evidence.** Removes a branch per terminal; asserted zero. Best number: no number. [DECISIONS D13](../../DECISIONS.md#devices). Code: `src/device/assembly/`.

### D-D22 Home ranges (ESpice N8): TAKEN

- **What it is.** Order the reduce's slot chunks so the worker that evaluated a cell also sums it.
- **Reasoning.** A cell written by one core and summed by another travels between their caches. ESpice lost 18% of its cycles to it at 8 threads. The core kept "same worker each time" but not "same worker for both", waiting for the bench to show it. The bench had two threads on one core, sharing the cache, so it could not.
- **Lesson.** A cost that only separate cores have was deferred to a machine without separate cores.
- **What would improve or reopen it.** PLAN 1B: each worker owns its devices and its rows. Measure the share of cells that cross workers and `assemble` at 16 cores.
- **Evidence.** Left until the bench showed the cost; ESpice lost 18% of cycles at 8 lanes moving staging lines between cores. Best number: 18% of cycles (measured, ESpice, 8 lanes). [DECISIONS D22](../../DECISIONS.md#devices). Code: `src/device/kernel/pull.zig`; PLAN 1B.

**2026-12-22, campaign (machine).** Take. Follows from who owns a block; needs real cores. [report](../../../research/campaign/machine/REPORT.md)

### D-M5 `request_reject_at` from a model: DISCARDED

- **What it is.** A model asks the host to retry at an earlier time.
- **Reasoning.** A model may ask for the step to be retried earlier. Nothing in the loop can act on it, so the state becomes NaN and the run fails loudly.
- **What would improve or reopen it.** Low priority: none of the four default models uses it. Turn it into a rejected step with the asked time as a breakpoint, which the loop already supports.
- **Evidence.** Gives NaN state today. Best number: no number. [DECISIONS M5](../../DECISIONS.md#the-production-models). Code: missing.

**2026-12-22, campaign (machine).** Discard. None of the four models asks, and the NaN it gives is loud. [report](../../../research/campaign/machine/REPORT.md)

### D-M6 Evaluation told its analysis, time and iteration: TAKEN

- **What it is.** VerA's `SimState`.
- **Reasoning.** Models that ask which analysis or iteration runs always hear "operating point". MOS1's Meyer capacitances in time need the truth, so its transient charges could not be mapped when this was decided.
- **What it assumed.** BSIM4, PSP103 and the diode never ask.
- **What would improve or reopen it.** Pass one flag, "static or time", as a card field; it adds no coupling to the iteration. Check MOS1 against ngspice.
- **Evidence.** Every evaluation is the DC one; MOS1's Meyer charges in time cannot be mapped. Best number: no number. [DECISIONS M6](../../DECISIONS.md#the-production-models). Code: missing (contract).

**2026-12-22, campaign (machine).** Take. A static-or-time flag as a card field: without it MOS1's transient charges cannot be mapped, and it adds no dependency. [report](../../../research/campaign/machine/REPORT.md)

### D-ML1 Production models behind one C entry table: TAKEN

- **What it is.** One precompiled object a model, called per chunk.
- **Reasoning.** A generated model is about 24,000 lines. Compiled in every test program it made builds run past 50 minutes. One object a model behind a table of functions, called once a chunk, costs nothing at run time (-2.4 to +4.6%, inside the noise) and is bitwise the inline build.
- **Lesson.** Calling per chunk in place of per device also gave 18 to 27%.
- **What would improve or reopen it.** None.
- **Evidence.** Same bits as inline; run time within the spread. Best number: per-chunk call 18 to 27% faster than per point (core). [DECISIONS ML1](../../DECISIONS.md#the-model-library-production-models-precompiled), [DECISIONS ML5](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: `src/device/vera/`.

### D-ML4 Production models on a card: OPEN (not testable here)

- **What it is.** The same model set compiled to PTX and SASS.
- **Reasoning.** The models would compile to a card the way they compile to a CPU object; only the place for it exists. It fell out of the plan until 2026-12-22.
- **What would improve or reopen it.** PLAN step 5, GPU path. See topic 08.
- **Evidence.** Only the seam exists. Best number: see topic 08. [DECISIONS ML4](../../DECISIONS.md#the-model-library-production-models-precompiled), [DECISIONS G8](../../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6). Code: missing.

**2026-12-22, campaign.** Priced, and better than this batch first said. **A card does not need a replay to win the evaluation.** Every device of eight steps in one launch, the exact equations, costs 5.4, 3.7 and 2.5 ms a run on `tran_chain_10k`, `sram_10k` and `ring_10k`; 16 cores need 34, 23 and 16 ms for the same work, and with r5t-R1 4.5, 20 and 10. One step at a time the card and 16 replaying cores are about equal (12 against 15 and 9.6 against 8.7 on the busy two; the chain is the host's). That is evaluation alone: the factor and the solves decide whether the data can stay there. [report](../../../research/campaign/evaluations/REPORT.md), `card.py`.

### D-G4 Splitting one lane's replay over cores in the calibrator: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it is a row about the host's cores in the calibration file.

- **What it is.** The row reads "about 1" because one lane's replay is serial.
- **Reasoning.** The row "gain of every core on one lane's replay" reads 1 because one replay is serial. See D-K6b.
- **What would improve or reopen it.** See D-K6b.
- **Evidence.** See D-K6b. Best number: 1 (core). [DECISIONS G4](../../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6). Code: `src/session/calibrate/host.zig`.

### D-D3 Declared pattern must be exact: TAKEN

- **What it is.** A device's dependency set equals its declaration, never a superset.
- **Reasoning.** A declared dependency must be exactly what the code computes, so no structural zero is stamped and a model change cannot hide a new dependency.
- **Lesson.** Exact against the code is not minimal for the circuit. BSIM4 staged 142 outputs, most of them zero, constant or collapsed for a given card; the prototype kernel needs 24 columns. The check answered the wrong question for the largest cost in the simulator.
- **What would improve or reopen it.** PLAN step 2: the pattern from the kernel's columns.
- **Evidence.** An over-wide pattern stamps zeros every iteration. Best number: BSIM4 still staged 142 outputs where a kernel needs 24 (PLAN 1A). [DECISIONS D3](../../DECISIONS.md#devices). Code: `src/device/model/contract.zig`; PLAN 2.

### ES06-4 `sqrt` in place of `pow` when the grading is one half: TAKEN

- **What it is.** Pick at set-up the root for junction exponents of 0.5.
- **Reasoning.** Junction capacitances use `(1 - v/pb)^-mj`; with the usual `mj = 0.5` that is a square root, 13% of two decks' time as `pow`. ngspice branches on it. The new kernels are made per card shape, which is the natural place to choose.
- **What it assumed.** Models whose evaluation is small (diodes, MOS1). In BSIM4 the share is lower and unmeasured.
- **Lesson.** Constant folding by card shape should be a checklist: exponents of 0.5 and 1, zero coefficients, switched-off effects.
- **What would improve or reopen it.** Read the kernels on branch `vera` for a `pow` with a constant exponent. Rounding class.
- **Evidence.** `pow` was 13% of two diode decks; ngspice branches the same way. Best number: 13% of a run (measured, ESpice). [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings). Code: branch `vera`.

**2026-12-22, campaign (machine).** Take. No `pow` left in the BSIM4 kernel (count). The same rule as es12-M1, in the generator. [report](../../../research/campaign/machine/REPORT.md)

### R3-T2 Packed `log1p`: pointer to r3-T2

**Settled 2026-12-22.** One idea, one verdict: [r3-T2](10b-device-evaluation-math.md#r3-t2-lane-exact-packed-log1p-expm1-tanh-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; width 8 falls to 0.81x on a body that calls it; best number 0.81 to 0.91x at width 8 (measured).

- **What it is.** The one math function that runs a lane at a time.
- **Reasoning.** Gompute's f64 `log1p` runs one lane after another, which made width 8 slower than 4 on a body that uses it.
- **What would improve or reopen it.** Search the straight-line kernels for `log1p`. If none calls it, close this.
- **Evidence.** Width 8 falls to 0.81x on a body that calls it. Best number: 0.81 to 0.91x at width 8 (measured). [build brief, 3. Decisions taken](../sources/lead/circuit-core-build-prompt.md#3-decisions-taken). Code: missing.

### mesfet-charge-of-state A MESFET's gate charge as two functions of the volts: DISCARDED

**2026-12-25.** Closed, measured.

- **What it is.** Statz' one gate charge split between drain and source by a function of state, so that the model remembers nothing.
- **Reasoning.** C's two capacitances are no slopes of any pair of charges. The natural split, by the smooth sign of vds, moves charge between the ends whenever vds passes its knee.
- **What would improve or reopen it.** A split whose slopes are C's within 1%; or harmonic balance that takes `C(v) dv/dt` in time itself, which would serve the HEMTs and the old MOS levels too.
- **Evidence.** 138 of 551 fC at the wrong end of a pass transistor, 268 of 555 at a drain that runs into its linear region, against 3.5 and 8.6 of C's sum (measured on ngspice's own points). [DECISIONS M20](../../DECISIONS.md), `research/models/mesfet_charge.py`.
