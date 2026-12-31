# Verdicts: patents, owner rules and references

### D-O-TI Joint solve for state and crossing time: DISCARDED

- **What it is.** Solve for the event time together with the step.
- **Reasoning.** The owner ruled it out on 2026-12-20. US 8,437,988 claims event detection followed by a joint solve of the state and the crossing time; Google Patents showed it active with an adjusted expiry of 2031-12-10. Every located event therefore has three outcomes only: no crossing, cut the step on its dense output, or reject and clip.
- **What it assumed.** Nothing about speed. The three outcomes cost one device evaluation an event and no solve.
- **What would improve or reopen it.** Not to be reopened by us. The test "owner rule O-TI" fails if a fourth outcome appears.
- **Evidence.** US 8,437,988, shown active to 2031-12-10. Best number: no number. [DECISIONS O-TI](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: test "owner rule O-TI" in `src/base/events/locate.zig`.

### D-O-BA Pre-summed conductances of skipped devices: DISCARDED

- **What it is.** Keep one summed matrix for all bypassed devices.
- **Reasoning.** US 10,002,217 covers keeping one summed matrix for all bypassed devices. First-order replay needs the skipped devices' stamps, so it must read each device's own cells.
- **What it assumed.** Reading the cells costs a pull per device output, about what assembly costs already.
- **Lesson.** This rule constrains PLAN 1C, not the linear solver where it is recorded. Whoever builds replay must know it.
- **What would improve or reopen it.** None.
- **Evidence.** US 10,002,217. Best number: at most some 150 GB of the 1,200 that a run of `layout_rw` takes from memory: 47 MB a system of matrix entries' cells, names and places, if no slot had an awake transistor (from the sizes, neither built nor run). It is the largest gain that the count of `tran-bytes` left, and it comes up again in other words: not to pull a slot again whose transistors all sleep, since its sum still stands. That sum is one of skipped devices, so it is this idea, and it was not tried. [DECISIONS O-BA](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: PLAN binding rule.

**2026-12-22, campaign (machine).** The machine batch built a block equation summed over replayed transistors before it had read this rule; the lead caught it. It is deleted from the loops and no result rests on it. A block solver is bound by the rule as replay is: each visit reads each device's own cells.

### D-O-NV New matrix written into the zeroed L+U pattern: DISCARDED

- **What it is.** Eliminate in place in the factor's own storage.
- **Reasoning.** US 9,170,836 covers writing the new matrix into the zeroed L+U pattern and eliminating there. Values pass through a per-worker work buffer instead. The lane factor keeps the rule with a buffer of one row's entries and still takes 6.04 us against KLU's 30.1.
- **What would improve or reopen it.** None.
- **Evidence.** US 9,170,836; values pass through a work buffer instead. Best number: with the buffer the lane factor still takes 6.04 us against KLU's 30.1 (prototype). [DECISIONS O-NV](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/replay.zig`.

### REF-P1 US 8,437,988 rule: DISCARDED

- **What it is.** See D-O-TI.
- **Reasoning.** Element (d) of its independent claims is a joint solve with the step as an unknown. Our three outcomes contain no such system. The gap round 4 found, "what does B5 do when the check fails", was closed by rejecting and clipping.
- **What would improve or reopen it.** Not ours to reopen.
- **Evidence.** Shown active, adjusted expiry 2031-12-10. Best number: no number. [r4 references, 3.2](../sources/r4/references/REPORT.md#32-us-8437988-b2), [DECISIONS O-TI](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: test in `src/base/events/locate.zig`.

### REF-P2 US 7,555,416 and the torn solver: TAKEN

- **What it is.** Linear networks solved apart from cells and matched by iteration.
- **Reasoning.** The owner decided to proceed. The comparison in round 4 lists the elements side by side: we split index sets and not circuits, solve the whole matrix by GMRES, impose no convergence condition and stop on the full residual. No legal conclusion is drawn.
- **What would improve or reopen it.** Its dependent claims were never read; nobody needs to unless the solver becomes a default.
- **Evidence.** Shown expired for unpaid fees, lapse 2017-06-30; ours preconditions one Krylov solve of the whole matrix. Best number: no number. [r4 references, 3.1](../sources/r4/references/REPORT.md#31-us-7555416-b2). Code: `src/solver/linear/torn_krylov/`.

### REF-P3 US 6,518,742 and the warped envelope: TAKEN

- **What it is.** Warped multi-time equation with a phase condition.
- **Reasoning.** The claims were not reached; the page showed the patent expired. S4 follows the published paper of the same authors (TCAS-I 50(7), 2003).
- **What would improve or reopen it.** Claims not read.
- **Evidence.** The method S4 implements; shown expired, 2019-10-29. Best number: no number. [r4 references, 3.3](../sources/r4/references/REPORT.md#33-other-patents-near-registered-items). Code: PLAN 5 S4.

**2026-12-22, campaign (machine).** Take. Recorded; its claims were not read. Nothing to build. [report](../../../research/campaign/machine/REPORT.md)

### REF-P4 US 6,577,992 and shared evaluation: TAKEN

- **What it is.** Instances of a subcircuit share an evaluation at identical voltages.
- **Reasoning.** Shown expired, so nothing is asked of us. It is listed because the memo of solved stages copies a whole subcircuit's solution at near-equal boundaries, which is nearer to this patent than device-level sharing was, and the records should say so.
- **What would improve or reopen it.** Add one line to DECISIONS when ST5 merges.
- **Evidence.** Shown expired, 2019-05-07. Best number: no number. [r4 references, 3.3](../sources/r4/references/REPORT.md#33-other-patents-near-registered-items). Code: branch `start`.

**2026-12-22, campaign (machine).** Take. One line in DECISIONS with the memo of solved stages. Shown expired. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-28.** Read to its claims: 1 walks a hierarchy and asks at each node whether the subcircuit's model values exist for its voltage state; 4 is the shared table of states. The later US 8,832,635 B2 (shown active to 2032-12-10) claims it for memory: groups of devices driven by a word line, values stored by the group's voltage state, others for idle groups. A circuit folded by its symmetry before the run ([rep-fold](04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken)) has no voltage states, no groups and no stored values; r3-dedup among awake transistors has states. Nothing is concluded here; the owner decides.

### REF-P5 US 7,650,271 and transient noise: TAKEN

- **What it is.** Random sources redrawn during a transient.
- **Reasoning.** A6 makes one forward and one backward sweep and draws no random numbers.
- **What would improve or reopen it.** None.
- **Evidence.** Shown expired by lapse 2018-01-19; A6 injects nothing random. Best number: no number. [r4 references, 3.3](../sources/r4/references/REPORT.md#33-other-patents-near-registered-items). Code: PLAN 5 A6.

**2026-12-22, campaign (machine).** Take. Recorded; nothing to build. [report](../../../research/campaign/machine/REPORT.md)

### REF-P6 Patents seen by title only: OPEN

**2026-12-22, campaign, both paths.** Not an idea that a run can judge. Marked as the owner's and counted as such.

- **What it is.** US 7,765,497, 8,200,470, 9,002,692, 7,373,289, 9,348,957, 6,480,816 and others.
- **Reasoning.** One title search per registered item was made in round 4. PLAN's rules on US 10,002,217 and US 9,170,836 come from round 5. The items that now carry the plan (straight-line kernels, awake threads, replay, the lane factor, the stage memo) have no search recorded in the sources on this list, beyond those two.
- **What would improve or reopen it.** The owner's call. A search is facts only; no conclusion.
- **Evidence.** Title search, one query an item, not a clearance search. Best number: no number. [r4 references, 3.3](../sources/r4/references/REPORT.md#33-other-patents-near-registered-items). Code: none.

**2026-12-22, campaign (machine).** Not now. Not ours to decide. What carries the plan now (straight-line kernels, relaxation in signal-flow order over a window, the block solve on a card) has had no patent search that the sources record. The owner should know before the paper. [report](../../../research/campaign/machine/REPORT.md)

### T-Lic Licence of the BSIM4 source: TAKEN

- **What it is.** `bsim4va.va` is CC-BY-NC 4.0: no commercial use.
- **Reasoning.** The Verilog-A BSIM4 in `models/` is licensed for non-commercial use only. The straight-line kernel is derived from it. The owner has said the project is open source and not monetised.
- **Lesson.** The restriction is known in one table row; a user who ships the core with the default model set would not see it.
- **What would improve or reopen it.** Put it in the README and in `-Dmodels`' help. A commercial user needs the C BSIM4's terms or another source.
- **Evidence.** Stated in the provenance table; the project is open source and not monetised. Best number: not a speed item. [PROVENANCE, The production models](../../PROVENANCE.md#the-production-models). Code: `models/LICENSES.md`.
