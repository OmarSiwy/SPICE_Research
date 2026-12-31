# Verdicts: the arithmetic inside a model

Divides, transcendentals, rewrites, tables, precision, and the older ways to put transistors in lanes. Topic: [10-device-evaluation.md](../10-device-evaluation.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### r5-W11 Batches sorted by region signature (lead protocol): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: sorting by region serves code with branches, and the kernel without them is about 30 times faster on both cards than ESpice's with them. No order of the instances is left to find.

- **What it is.** Run VerA's branching code at width 4 or 8 on points grouped by the arms they take. The first unfinished point steers a batch; points that disagree run again. `contract.region` hashes the arms into 16 bits; sorting by it brings runs a batch from 2.7-3.7 to 1.00-1.10 at width 4.
- **Reasoning.** Round 4 measured 1.9 to 2.7x a point for perfectly sorted synthetic points, and FIDELITY planned x0.45. Built on `cc-vera`, three runs gave 0.75-0.84x on spread points, 0.87-1.01x on logic at width 4 and 0.91-1.24x at width 8. Chunks of 57 leave 22 to 69% of points without a partner, and sorting by the exact signature of the same point is not available in a simulator.
- **What it assumed.** The ceiling of any such scheme is 267 ns (width 8, one region). K1 takes 78 without sorting, so the discard gets stronger with today's numbers.
- **Lesson.** A best case (exact signature, 2,048 points) was carried into a plan as an expectation. The kill came from building it in the real batch shape.
- **What would improve or reopen it.** A model that cannot be if-converted. Then batches of thousands, not 57.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r4 models, 4.3 Data](../sources/r4/models/REPORT.md#43-data-dependence-and-the-lead-protocol), [fidelity audit, 3. Ordered](../sources/lead/FIDELITY.md#3-ordered-work-list) (W11), [PLAN, Not built](../sources/lead/PLAN.md#not-built-and-why).
- **Best number.** 0.75 to 1.24x (built on `cc-vera`). **Where:** dropped on branch `vera` (5c2477f).

### r4-M2 `ddx` as a per-point primitive (V6, es12 row 9): TAKEN

- **What it is.** Let a model that uses `ddx()` keep `batch_ok`. VerA renders `ddx` as a scalar read, which pins the lanes. A primitive returning one value a point removes the pin.
- **Reasoning.** `ddx` was the only blocker for BSIM4 and PSP103 (traced, round 4) and denies 31 of ESpice's 88 models. Alone it gives no speed: it only opened sorted batches, which lost. In K1 `ddx` reads come from forward mode on the same graph. DEVICE_INTERFACE on branch `vera` marks V6 answered in the fork.
- **What it assumed.** It was worth having for sorted batches; it is now worth having for models without a kernel.
- **Lesson.** ESpice ranked it last "because it pays nothing alone" and it stayed undone for two rounds, so nobody could measure what stood behind it.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r4 models, 5. Candidates](../sources/r4/models/REPORT.md#5-candidates), [ESpice 12, 5. The instance axis](../sources/espice/12-math-and-contract.md#5-the-instance-axis), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none alone. **Where:** V6; VerA fork.

**2026-12-22, campaign (machine).** Take. Built in the VerA commit `main` pins. No speed of its own. [report](../../../research/campaign/machine/REPORT.md)

### V14 Region signature returned by the batched call: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: it returns the sort key of r5-W11, and nothing is sorted on a card (r5-W11, measured there).

- **What it is.** Sort key as a by-product of the evaluation instead of a separate call. A separate `region` call costs 0.82 to 0.94 of a values-only `evalQ`; returned by the call itself it is nearly free.
- **Reasoning.** It served sorted batches (r5-W11). With straight-line kernels nothing sorts.
- **What it assumed.** Sorted batches are the way to SIMD.
- **What would improve or reopen it.** Only with r5-W11.
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera), [r4 models, 4.3 Data](../sources/r4/models/REPORT.md#43-data-dependence-and-the-lead-protocol).
- **Best number.** 0.82 to 0.94 of a values-only call saved (measured). **Where:** V14, not needed.

**2026-12-22, campaign (machine).** Discard. Processor: closed: nothing sorts by region since the straight-line kernels. Card: closed: the same. [report](../../../research/campaign/machine/REPORT.md)

### es-lane-eval ESpice's four instances a call, vector `exp` only: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it packs four instances into one processor vector for the calls alone; a card gives every instance a thread.

- **What it is.** Run four scalar evaluations side by side and vectorise only the transcendental calls. `points.zig` on `perf/lane-eval`: W scalar duals, `exp`, `log` and `pow` in one vector call, arithmetic still scalar.
- **Reasoning.** 6.3% fewer cycles on a MESFET oscillator, 14% more on a diode bridge whose diodes sit in opposite regions. It breaks even at 1.14 runs a batch where netlist order gives 1.8 to 2.6, so it loses on MOSFETs. A four-point body is about 290 KB of code.
- **What it assumed.** VerA's scalar arithmetic stays. K1 replaces it entirely, so the discard holds.
- **Lesson.** Vectorising the calls leaves the 78% of an evaluation that is not in them.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, 5. The instance axis](../sources/espice/12-math-and-contract.md#5-the-instance-axis).
- **Best number.** 6.3% on one deck (ESpice-measured). **Where:** not ported.

### es-SoA Struct-of-arrays point family over VerA's branching code: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: it is a layout for code with branches. ESpice's branching BSIM4 has a slope of about 15 ns a transistor on an H100 and 21 on an A100, the straight-line one 0.44 and 0.75.

- **What it is.** Every value and lane holds W points; branches through the lead protocol. VerA's own batch family. ESpice bounded it at 11 to 15% of a BSIM4 chain and 31 to 36% of a PSP103 ring, if VerA's ratios held.
- **Reasoning.** It is r5-W11 seen from ESpice. The roofline said at most 1.6x on adds and 2.2x on multiplies on AVX2, because the derivative lanes already fill the vector. That ceiling is real for forward duals with branches; K1 escapes it by removing both.
- **What it assumed.** Forward lanes, AVX2, code with branches.
- **Lesson.** A roofline of one design is not a limit of the problem: "the instance axis is closed at 1.05x" stood for two projects and the true figure is over 10x.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, 5. The instance axis](../sources/espice/12-math-and-contract.md#5-the-instance-axis), [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect).
- **Best number.** 1.26 to 1.71x bound (VerA-measured, own baseline). **Where:** not ported.

### r5-eval-rcp Approximate reciprocal plus Newton: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: a card has no divide unit, so its divide is already an estimate and Newton steps, 8 slots of the pipe; halving that for all 66 divides and 15 roots is 2.4 to 2.7% of the loop at most. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** `rcp14` and `rsqrt14` refined to full precision instead of the divider. Two Newton steps after the 14-bit estimate, for the 66 divides and 15 roots.
- **Reasoning.** 80 against 75 ns for divides and 92 against 73 for roots on Sapphire Rapids. Sixteen lanes of independent work keep the pipelined divider busy without waiting on it. llvm-mca puts Zen 4 at 12% fewer cycles for the whole kernel with real divides.
- **What it assumed.** A pipelined 512-bit divider. Holds on both CPUs we target; AVX2 has no f64 estimate at all.
- **What would improve or reopen it.** A card, where an f64 divide takes 8 FP64 slots (r4): the `gpu` topic.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).
- **Best number.** 80 against 75 ns (prototype). **Where:** none.

### r5-rcp-share One reciprocal a divisor (ESpice's M2 and M3, round 4's M3, V20): TAKEN

- **What it is.** `a/b` as `a*(1/b)`, the reciprocal shared by value, partials and every other quotient over b. Four sources reached it apart. ESpice: 100 of BSIM4's 252 divides divide by a card constant (`divC`), and a dual divide spends two divisions. Round 4: 383 hardware divides an evaluation. Round 5: 143 divides become 66.
- **Reasoning.** ESpice bounded the exact form at 0.8% and the rounding form at 2.5% of a run; round 4 at 16 to 19% of an evaluation; the kernel measured 137 to 94 ns together with constant merging. The small bounds were right for scalar code where the divider overlaps other work. In vector code the divider is the narrowest port. It changes last bits, class rounding.
- **What it assumed.** Exactness against VerA's bits was valued above speed. The kernel's oracle is a tolerance.
- **Lesson.** Round 3's equality saturation found this very rule at 1.57x on a toy model and dismissed it as already known (r3-X10). It was never built until round 5.
- **What would improve or reopen it.** For VerA's own path (V20) it is still open: at most 16 to 19% of `evalQ` for models without a kernel.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [ESpice 12, M2](../sources/espice/12-math-and-contract.md#m2-reciprocals-of-setup-constant-divisors), [ESpice 12, M3](../sources/espice/12-math-and-contract.md#m3-the-divider-in-the-dual-family), [r4 models, 5. Candidates](../sources/r4/models/REPORT.md#5-candidates), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera) (V20).
- **Best number.** 143 divides to 66; part of 137 to 94 ns (prototype). **Where:** PLAN 1A; V20 for VerA's path not built.

**2026-12-22, campaign (machine).** Take. 77 divisors, none twice (count). Built. Going further does not pay: cm-divide. [report](../../../research/campaign/machine/REPORT.md)

### es12-M1 `pow` as ngspice writes it: TAKEN

- **What it is.** Square root when the exponent is one half, multiplies for 2 and 3, `exp(k log x)` otherwise. ngspice special-cases a grading coefficient of 0.5 and says it saves up to 10% of a job. ESpice's `mos1.va`, `mos2.va` and `diode.va` call `pow`.
- **Reasoning.** ESpice inferred 8 to 9% of one thread on a MOS1 amplifier and nothing on BSIM4, which runs no `pow`. The kernel generator's reader applies exactly these rules. The five source sites and VerA's stage 2 were never timed in the core. Not inside `pow` itself: a shortcut there broke its monotonicity.
- **What it assumed.** Scalar `pow` at 13.8 ns. With a kernel the question vanishes; without one it stays.
- **Lesson.** A cheap finding with ngspice's own comment behind it waited in a list.
- **What would improve or reopen it.** For MOS1, MOS2 and diode on VerA's path: rewrite the five sites, time a diode bridge. Kill under 3%.
- **Evidence.** [ESpice 12, M1](../sources/espice/12-math-and-contract.md#m1-pow-as-ngspice-writes-it).
- **Best number.** 8 to 9% on one deck (ESpice, inferred). **Where:** in the kernel generator; the `.va` sites unchanged.

**2026-12-22, campaign (machine).** Take. The generator's reader applies it: no `pow` is left in the kernel. The `.va` sites of the small models were not timed. [report](../../../research/campaign/machine/REPORT.md)

### es12-M4 Fused multiply-add bodies for the scalar `exp`, `log`, `pow`: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: no scalar library function is called in the kernel a card runs; its functions are the kernel's own, the same source and the same bits as the host's.

- **What it is.** Rewrite Gompute's functions with explicit FMA. ARM's reference forms: `exp` 21 to 14 operations, `log` 24 to 18, `pow` 69 to 48.
- **Reasoning.** Measured 1.38x, 1.24x and 1.64x with FMA and 40 times slower without. ESpice's owner decided on two bodies chosen at compile time. In this core K5 replaces them inside kernels, so the remaining users are VerA's path, set-up code and hand-written models.
- **What it assumed.** Calls into a library from scalar code.
- **What would improve or reopen it.** Models that keep VerA's path, if profiles show them. It must stay one class of bits a target.
- **Evidence.** [ESpice 12, M4](../sources/espice/12-math-and-contract.md#m4-fused-multiply-add-in-gomputes-pow-exp-and-log), [ESpice 12, Measured](../sources/espice/12-math-and-contract.md#measured-2026-11-11).
- **Best number.** 1.24 to 1.64x a call (ESpice-measured). **Where:** superseded by K5 in kernels.

### es12-M5 Cheaper calls: two-lane `exp`, register-preserving entry: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it makes calls cheaper, and the kernel a card runs has none.

- **What it is.** Pack independent calls of one instance, or keep vector registers across a call. 86 calls an evaluation spill every vector register: 1,988 stack moves, 15% of its samples.
- **Reasoning.** Two lanes cost 0.66 (`exp`) and 0.76 (`log`) of scalar, at most 0.9% of a run; Zig 0.18 has no convention that keeps the registers. ESpice closed both. K1 removes calls altogether by inlining vector bodies.
- **What it assumed.** The calls stay. Holds as a verdict on calls.
- **Lesson.** The profile showed the disease (15% stack traffic); the levers treated the symptom.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, M5](../sources/espice/12-math-and-contract.md#m5-calls-vector-forms-and-clobbered-registers), [ESpice 12, Measured](../sources/espice/12-math-and-contract.md#measured-2026-11-11).
- **Best number.** at most 0.9% (ESpice-measured). **Where:** none.

### es12-G1 One range test in `exp` instead of two: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: the card runs the host's straight-line kernel bit for bit (0 of 76,000 values differ, measured), and its exp has no range test to merge.

- **What it is.** Merge the inf/NaN test into the tiny/huge test. One compare a call and 630 instructions a kernel instance fewer.
- **Reasoning.** 3.01 ns before and after.
- **What it assumed.** Scalar `exp`. K5 has no branch.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, Measured](../sources/espice/12-math-and-contract.md#measured-2026-11-11).
- **Best number.** 0% (ESpice-measured). **Where:** none.

### es12-inline Inline `exp`'s main path at every site: DISCARDED

**2026-12-22, campaign, both paths.** On a card: taken there as on the CPU: the straight-line kernel holds every exp and log inline and makes no call; it was measured that way, 0.555 ns a transistor on an H100.

- **What it is.** Copy 45 instructions to 63 sites. To save the call.
- **Reasoning.** ESpice argued that calls take 0.1% of samples and 13 instances would each grow by 2,800 instructions. The kernel does inline `exp` and `log`, once a shape, and its code is 23 KB: that is where the stack traffic went.
- **What it assumed.** 13 inlined copies of a 66 KB function. Under K1 the argument reversed.
- **Lesson.** The samples on the call instruction are not the cost of calling.
- **What would improve or reopen it.** None; taken inside K1.
- **Evidence.** [ESpice 12, Closed leads](../sources/espice/12-math-and-contract.md#closed-leads).
- **Best number.** none. **Where:** superseded by K1.

**2026-12-22, campaign (machine).** Discard. Processor: closed: the kernel holds no call. Card: closed: the kernel holds no call. [report](../../../research/campaign/machine/REPORT.md)

### es12-softplus A kernel for `ln(1 + exp(x))`: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: the saving was put at 5% of an evaluation, and 5% fewer operations are 0.8 to 0.9% of the loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** One function in place of an `exp` and a `log`. 28 of BSIM4's 47 written `log` sites have this form.
- **Reasoning.** ESpice argued it saves 20% on those pairs and needs new numerics. In the kernel `exp` and `log` are 16 of 76.5 ns; if a direct kernel replaced half of the pairs at half their cost the gain would be about 4 ns (argued here), 5%.
- **What it assumed.** Scalar calls at 3 to 4 ns. The share is unchanged under K1, about a fifth.
- **What would improve or reopen it.** Low value now. If tried: a direct polynomial on [-8, 8] with the asymptotes by select, checked against 60 digits; kill under 4 ns.
- **Evidence.** [ESpice 12, Closed leads](../sources/espice/12-math-and-contract.md#closed-leads), [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go).
- **Best number.** about 4 ns (argued here). **Where:** none.

**2026-12-22, campaign (machine).** Discard. 2 pairs among 14 exp and 8 log, about 2% of the arithmetic (count). Processor: closed, counted: under 2% of the kernel. Card: closed, priced: 2% of 0.555 ns an instance. [report](../../../research/campaign/machine/REPORT.md)

### es12-M8 One math library for set-up and evaluation: OPEN

- **What it is.** The same bits from card preparation, constant folding and the kernel. VerA's set-up calls `contract.gm`, the family `gompute.math`; a hoist from evaluation to set-up moves a call from one to the other.
- **Reasoning.** ESpice's test over 1.47 million inputs a function found `exp`, `log`, `pow`, `expm1`, `log1p`, `tanh` equal, and `log10`, `sinh`, `cosh`, `atan` different. The kernels add a third provider, K5, on purpose inexact against the other two.
- **What it assumed.** Exact-class levers. K1 is tolerance class, so a mixed provider only matters where bits are compared: 1 against N workers and widths, which use one provider each.
- **What would improve or reopen it.** Keep a differential test if any model runs both paths in one session.
- **Evidence.** [ESpice 12, M8](../sources/espice/12-math-and-contract.md#m8-one-math-provider-for-setup-and-core), [ESpice 12, Measured](../sources/espice/12-math-and-contract.md#measured-2026-11-11).
- **Best number.** equal on 1.47 M inputs for six functions (ESpice-measured). **Where:** ESpice only.

### r3-T2 Lane-exact packed `log1p`, `expm1`, `tanh`: DISCARDED

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** Vector bodies with the scalar's bits for the functions that still run one lane at a time. f64 `log1p` calls a scalar routine once a lane, which held a device-shaped body to 1.96x at width 4 and made width 8 slower than 4.
- **Reasoning.** Proposed in round 3 with a kill line (under 1.2x) and never run. BSIM4 and PSP103 use neither function in their cores, which is why nobody needed it. MESFET, HEMT and behavioural models do.
- **What it assumed.** The dear models are the two production MOS models.
- **Lesson.** A hook with a kill experiment that nobody was asked to run.
- **What would improve or reopen it.** Write `log1p` and `expm1` as K5 was written; time the hand-written device body at width 8.
- **Evidence.** [r3 toolchain, 7. Candidates](../sources/r3/toolchain/REPORT.md#7-candidates), [build brief, 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Discard. No `log1p`, `expm1` or `tanh` in the six production kernels (count). Processor: closed, counted: nothing calls them; open again with the first kernel that does. Card: closed, counted: the same kernels. [report](../../../research/campaign/machine/REPORT.md)

### es12-small Small algebraic rewrites: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: at most 14 divides fewer of 66, which is under 1% of the loop, since halving all 81 divides and roots is worth 2.4 to 2.7% at most. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** `(a/b)/c`, `a/(b/c)`, `x/exp(y)`, `exp(a)exp(b)`, `ln(ab)`. Counted in the source: 7, 5, 2, 0 and 0 sites in BSIM4; 9, 4, 18, 0 and 0 in PSP103.
- **Reasoning.** Too few to matter. PSP103's 18 `x/exp(y)` would each save a divide; the kernel's shared reciprocals already take most.
- **What it assumed.** Counts; hold.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, 4. Strength](../sources/espice/12-math-and-contract.md#4-strength-reductions-the-compiler-could-prove).
- **Best number.** 0 to 18 sites (count). **Where:** none.

**2026-12-22, campaign (machine).** Discard. Processor: closed, counted: no pow, no divisor twice in the kernel's 1,714 operations. Card: closed, counted: the same operations. [report](../../../research/campaign/machine/REPORT.md)

### r3-X10 Equality saturation of device equations: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: 1.01x with exact rules is 0.2% of the loop there; the 1.57x came from one rule that the straight-line kernel already has. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Search all rewrites of the model's equations for the cheapest form. An e-graph over values and derivatives, cost 6 a divide and 25 an `exp`.
- **Reasoning.** On a toy MOS body it gave 1.01x with exact rules and 1.57x with rounding rules, all from one rule: division by a constant as a multiplication. Pruning lanes and sharing subexpressions gave 2.64x before it. Those two are what K1 does.
- **What it assumed.** Exact class only counted, one 21-output toy, and a kill line at BSIM4's scale that was never run ("dead if under 10% on BSIM4's intermediate form"). K1's graph now exists, so the test is cheap.
- **Lesson.** It was filed as "a lever of 1%". Its own table said that sharing and one reciprocal are worth 4x; the finding was in the discarded report.
- **What would improve or reopen it.** Run a saturation or a peephole search on the 1,592-operation graph. Kill under 5% of operations. Expect little.
- **Evidence.** [r3 crossfield, X10](../sources/r3/crossfield/REPORT.md#x10-equality-saturation-on-device-equations-with-derivatives), [r3 audit, 5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked).
- **Best number.** 1.57x on a toy, one rule (count). **Where:** none.

### es12-sliced Sliced, out-of-line cores: DISCARDED

- **What it is.** One shared body a role instead of 13 inlined copies. BSIM4's evaluation text was 947 KB over 13 instances.
- **Reasoning.** It is about binary size, not speed. The core compiles each model once into a library with separate `transient`, `static` and `values` bodies, which is the same split.
- **What it assumed.** ESpice's forced inlining.
- **What would improve or reopen it.** If many shapes are linked (23 KB each) text size returns as a question of instruction cache.
- **Evidence.** [ESpice 12, M7](../sources/espice/12-math-and-contract.md#m7-contract-facts).
- **Best number.** 947 KB (ESpice, count). **Where:** `models/` library.

**2026-12-22, campaign (machine).** Discard. The kernel's bodies are apart already (transient, static, values). [report](../../../research/campaign/machine/REPORT.md)

### bott-2 Library writes 16 elements' outputs at a time: TAKEN

- **What it is.** Buffer the outputs of 16 instances, then write column by column. 142 columns written one value at a time touch 142 lines an instance.
- **Reasoning.** BSIM4's entry fell from 1,241 to 872 ns at 64 elements (measured in core), same bits. The largest gain any store order gave.
- **What it assumed.** 142 outputs. With 24 whole vectors are stored and the buffer has nothing to do.
- **Lesson.** Nearly a third of "evaluation" was writing results.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [bottlenecks, 2. Ranked](../../../research/bottlenecks/REPORT.md#2-ranked-fixes) (item 2).
- **Best number.** 1,241 to 872 ns (in core). **Where:** `src/device/vera/evaluate.zig` (9d65a5d).

### r1-tables Tables or splines for device models: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: the 1,536 bytes a transistor of the smallest table take 0.52 ns at an H100's copy rate and 0.93 at an A100's, if every read were in order, against 0.44 and 0.75 ns for computing it (measured); and the table misses ngspice's tolerance. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Interpolate currents, charges and partials from a grid over bias. A grid over vgs, vds, vbs with 8 corners a point. ESpice's A2-era surrogates and round 3's three-dimensional tables are the same idea.
- **Reasoning.** Round 3: 17 MB and 512 gathered bytes an output at reltol 1e-3 (measured). Round 5: 24 outputs from 8 corners are 192 loads against K1's 368 instructions a transistor, at an accuracy ngspice's tolerance would not accept (argued). Memory-bound against compute-bound.
- **What it assumed.** Gathers cost a load a lane. The gap has widened: K1 cut the compute side by 10x and the table side did not move.
- **What would improve or reopen it.** A model that cannot be if-converted and is slow, or a table on fewer dimensions (junction charge of one voltage).
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r1, D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected), [r3 audit, 5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked).
- **Best number.** 192 loads against 368 instructions (argued). **Where:** none.

**2026-12-22, campaign (machine).** Discard. 192 loads a transistor against 1,714 operations in eight lanes. Processor: closed, counted: 192 scattered loads against some 214 vector operations a transistor. Card: closed, priced: 192 scattered reads of a 32-byte sector are 1 GB at 163,840 instances, 340 us at 2.95 TB/s against 91. [report](../../../research/campaign/machine/REPORT.md)

### r1-A3 Delta-anchored evaluation in f32: DISCARDED

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (device: never tested; gpu: never tested). `docs/DEVICE_INTERFACE.md` section 8 keeps room for `eval_delta`; accuracy was measured on a toy, speed never.

- **What it is.** Evaluate only the change since an f64 anchor, in single precision. Per instance keep the accepted point and intermediates in f64; compute `df`, `dq` by delta rules in f32 (`d(ab) = a db + b da + da db`, `d(exp a) = exp(a) expm1(da)`). `F = F_anchor + df`.
- **Reasoning.** Accuracy was measured on a 4-unknown toy: errors 2.5e-17 to 7.5e-12 A as the change grows. Speed was only argued: 3 to 5 f32 operations an operation, over the budget of 2 where f64 runs at half rate. So it was kept for consumer cards. It was never generated for BSIM4. A region change between anchor and point needs an f64 fallback, which breaks straight-line code.
- **What it assumed.** A CPU with 8 f64 lanes and 900 ns evaluations. At 76 ns the CPU gain is at most the 16-lane ratio, about 2x, before the delta rules' cost, so it still loses on a CPU.
- **What would improve or reopen it.** Consumer cards only. First step unchanged: generate the delta body for BSIM4 and count; kill over 5x the value operations.
- **Evidence.** [r1, A3.](../sources/lead/RESEARCH-challengers.md#a3-delta-anchored-device-contract-delta-mna), [r2, A3.](../sources/lead/RESEARCH-challengers-v2.md#a3-delta-anchored-device-contract-stands-on-h1-only-as-a-tolerance-class-kernel-dead-on-h0-and-h2-one-part-is-promoted-b8).
- **Best number.** 7.5e-12 A worst (toy, measured). **Where:** contract leaves room (`eval_delta`).

**2026-12-22, campaign (machine).** Discard. 3 to 5 single operations for each double one, at half the price: 1.5 to 2.5 times the cost. Processor: closed, priced: single precision at 16 lanes costs 38 ns against 78 (r5), so at best 1.5 times slower. Card: closed, priced: f64 runs at 1 to 1.8 and 1 to 2 of f32 on an H100 and an A100, the same loss; on a card with slow f64 it stays open. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-f32 Single precision for early iterates: OPEN

**2026-12-22, campaign, both paths.** Judged again as its page asks, on busy circuits: f32 currents and charges in the iterates before the last. At 24 bits a window of 8 takes 4 to 21% more rounds on `logic_1k`, `ring_1k`, `sampler_1k` and `sram_1k` and 31% on `tran_chain_10k`; at the 18 bits a real f32 kernel may leave, 34 to 56%. Narrow only while an update is over 1,000 tolerances, it still costs 5 to 23% at a window of 8 and covers a third of the evaluations. The line was one extra iteration in twenty. Closed; the slopes alone may be narrow (ES-H1). Without a window it was not counted.

- **What it is.** Evaluate the first iterates of a step at 16 f32 lanes and the last in f64. The same kernel at f32. The accepted iterate is always f64, so only the path changes.
- **Reasoning.** 38 ns against 76 at 16 lanes (measured). Closed because on the 13 quiet cases evaluation is already the smaller part, at most a third of it is early iterates, and the iteration count was not checked.
- **What it assumed.** Quiet cases with replay. On a busy 10,000-transistor circuit evaluation is most of the run again, and with about two iterates a step up to a quarter of it could go (argued here).
- **Lesson.** Closed on a share taken from one kind of circuit.
- **What would improve or reopen it.** `OPEN: re-judge` on the busy set only: f32 first iterate on `logic_10k`, iterations must not rise. Kill under 10% of the run or one extra iteration in twenty.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).
- **Best number.** 38 against 76 ns (prototype). **Where:** none.

### es12-M6 Lazy costly arms, and f32 derivative lanes on consumer cards (G4): OPEN

**2026-12-22, campaign, both paths.** Two ideas, both with their own rows by now: arms are ES-ARMS, slopes in f32 are ES-G4, safe on 21 cases. Only a card poor in f64 can say what they are worth: run E.

- **What it is.** On a card with slow f64, branch around `exp` and carry derivatives in f32. VerA evaluates both arms on a card. ESpice's static count puts 63 to 69% of the f64 work in the lanes and up to 28% of the rest in arms not needed.
- **Reasoning.** Both are inferred from counts, neither was run. With eliminated partials there are fewer derivative operations than forward lanes had, so the lane share falls and the counts need redoing.
- **What it assumed.** Forward duals on an RTX 4060.
- **What would improve or reopen it.** Belongs to the `gpu` topic; recount on K1's graph first.
- **Evidence.** [ESpice 12, M6](../sources/espice/12-math-and-contract.md#m6-fp64-poor-cards-the-speculation-policy-and-f32-lanes), [ESpice 12, 7. The GPU](../sources/espice/12-math-and-contract.md#7-the-gpu).
- **Best number.** 28% and 63 to 69% of f64 operations (inferred). **Where:** none.

**2026-12-22, campaign (machine).** Not now. Needs a card with slow f64; none is rented here. [report](../../../research/campaign/machine/REPORT.md)

### cm-divide Several reciprocals from one divide, or from an estimate: DISCARDED

- **What it is.** The kernel's 77 reciprocals from 30 divides (products there and back), or each from the processor's 14-bit estimate and two Newton steps.
- **Reasoning.** By throughput the divider looked like the bound on Intel. Timed it is not: sharing costs 1 to 10% at width 8 on Granite Rapids, Ice Lake and Zen 4, estimates give x0.99 to 1.21. Sharing also moves outputs by up to 3e-2 of their row's scale at 4 V, where a difference of near equals sits on a reciprocal; the line was 1e-9.
- **Lesson.** A port's count is not a bound until something is timed.
- **What would improve or reopen it.** A processor with a slower divider.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).
