# Verdicts: compiling the model

Straight-line kernels: what they fix, fold, eliminate and guard. Topic: [10-device-evaluation.md](../10-device-evaluation.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### r5-eval-K1 Straight-line model kernel per card shape: TAKEN

- **What it is.** Compile BSIM4 to one branch-free vector body per shape of card (its flags and its 0/±1 values), 24 outputs. A shape is a few cards that take the same arm of every branch the card decides. The compiler fixes the flags, drops dead arms, turns every branch on a voltage into both arms and a select, folds `x*0`, `x*1` and constants, turns `a/b` into `a*(1/b)` with `1/b` shared, and forms the partials on the same graph (r5-eval-K3). Leaves are the three voltages against the source, not four node voltages. Constant-only arithmetic goes to a set-up program that fills one table a card. Out comes `Kernel(W)`: no branch, no loop, no table, no call.
- **Reasoning.** Step by step on one BSIM4 (prototype, Sapphire Rapids, one core): VerA's library entry 900 to 1,050 ns; the same model straight-line with source arithmetic 137 ns; one reciprocal a divisor and merged constants 94 ns; eliminated partials 78 ns. Zen 4 gives 80.5 ns at width 8 against VerA's 1,111, 13.8x, so the kill line (111 ns) passed on real hardware. The check reran 14 classes of 4,096 points: currents within 1.9e-13. VerA's fork now generates it: 84 ns against 892 (its own benchmark, commit f7a83675), matching `evalQ` to 2e-13. The gain has two sources: eight transistors a vector, and less arithmetic. 177 of 383 set-up reals are 0 or ±1 on both cards, and folding them alone removes a third of the work.
- **What it assumed.** One core, points spread over all regions, two bench cards and one PTM card. The core's own evaluate region had not been timed with it when this was written.
- **Lesson.** Four rounds looked for a cheaper dual number, a sorted batch or a cheaper `exp`. The gain came from changing what is compiled. ESpice had even listed "branchless core on the host" and closed it by pricing the branch misses (2.5% of cycles) instead of what the branches prevent (es12-branchless).
- **What would improve or reopen it.** `tran_chain_100`'s evaluate region above 10 ms on one worker, or an accepted grid that leaves ngspice's, kills it in the core. Improve it by counting how many shapes a foundry library needs (r5-eval-K6).
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [r5 evaluation, 3. K1 to K5](../sources/r5/evaluation/REPORT.md#3-k1-to-k5-how-to-build-it), [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines), [r5 check, 6. Evaluation K1](../sources/r5/check/REPORT.md#6-evaluation-k1); example [`kernel_lanes.zig`](../examples/kernel_lanes.zig); code on branch `vera`: `src/device/vera/kernel.zig`, `build/shapes.zig`.
- **Best number.** 76 to 87 ns against 900 to 1,111 (prototype; 80.5 on Zen 4); 84 against 892 in the VerA fork. **Where:** PLAN 1A; branch `vera`, not on `main` at 12c8d9b.

**2026-12-22, campaign (machine).** Take. 86 to 91 ns a transistor in the core at width 8 with AVX-512, 164 on an AVX2 processor (runners). In the core, not only alone: the whole region is 96 to 102 ns a transistor at 10,000 on AVX-512 (runners, indicative). [report](../../../research/campaign/machine/REPORT.md)

### es12-branchless Branch-free core on the host: TAKEN

- **What it is.** Remove every bias-dependent branch; ESpice discarded it, wrongly, and K1 is it. Compute both arms of every bias-dependent branch.
- **Reasoning.** ESpice closed it: 0.81% of branches miss and all misses are 2.5% of cycles, so removing them buys at most 2.5%. The arithmetic is right and the conclusion wrong. Branches do not cost misses here; they forbid putting transistors in lanes. Taken as r5-eval-K1.
- **What it assumed.** One instance an evaluation.
- **Lesson.** The most expensive wrong discard in these sources: an upper bound computed for one effect of a change was used as the bound of the change. Ask what the obstacle prevents, not what it costs.
- **What would improve or reopen it.** Nothing left; K1 is the test.
- **Evidence.** [ESpice 12, Closed leads](../sources/espice/12-math-and-contract.md#closed-leads), [ESpice 12, The profile](../sources/espice/12-math-and-contract.md#the-profile).
- **Best number.** bounded at 2.5%; is over 10x. **Where:** taken as K1.

**2026-12-22, campaign (machine).** Take. Built, as K1. [report](../../../research/campaign/machine/REPORT.md)

### r5-MCAST Design-specific models (IBM's MCAST): TAKEN

- **What it is.** Published precedent: generate model code for the devices of one design. The compiler inserts the design's parameters and emits specialised code.
- **Reasoning.** Its abstract reports up to 10x on evaluation; the paper was not read. It is the only published support found for K1's size of gain. No SIMD if-converted BSIM4 was found in print. Cadence's US 7,574,342 covers converting a model with a parameter value inserted and saving the result; Google lists it as expired, an assumption it states itself.
- **What it assumed.** Not applicable.
- **What would improve or reopen it.** The owner may want the patent's term checked; the reports give no legal opinion.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); [IBM abstract](https://research.ibm.com/publications/design-adaptive-device-modeling-in-model-compiler-for-efficient-and-accurate-circuit-simulation), [US 7,574,342](https://patents.google.com/patent/US7574342).
- **Best number.** up to 10x (published abstract). **Where:** PLAN 1A.

**2026-12-22, campaign (machine).** Take. A precedent for K1; built. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-K2 Constants per lane: mixed cards in one vector: TAKEN

- **What it is.** The table holds one constant a lane, so n, p and any card of a shape share a vector. `K[i]` is a vector, not a broadcast scalar. A block of 8 may hold eight different transistors of one shape; the per-lane table is 18 KB for BSIM4.
- **Reasoning.** 78.8 ns against 78.0 with one card a block (prototype): free. It removes the reason small circuits could not fill a vector, since a chain of 100 has 50 n and 50 p. It also lets a wave of one n and one p be one width-2 call.
- **What it assumed.** The table fits L1 beside 23 KB of code. That holds for a few shapes, not for many shapes interleaved.
- **Lesson.** The interface groups instances into one batch a card (geometry sits on VerA's card), so batching by shape has to be built above it.
- **What would improve or reopen it.** Not decided in the sources: whether the core batches by shape today. On branch `vera` a run still takes one card pointer (`kernel.library.Run.card`), so mixed blocks look missing. Test: 50 n + 50 p in one batch, evaluate time against two batches; kill under 5%.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r5 evaluation, 3. K1 to K5](../sources/r5/evaluation/REPORT.md#3-k1-to-k5-how-to-build-it).
- **Best number.** 78.8 against 78.0 ns (prototype). **Where:** PLAN 1A; per-lane tables not seen in `src/device/kernel/library.zig` on branch `vera`.

**2026-12-22, campaign (machine).** Take. Lists of 4 to 8 transistors of two cards: x0.51 to 0.58; 16: x0.68 to 0.77; 64: x0.99 to 1.13 (timed). Taken for lists and small blocks. Two forms: a blend a constant (free on Ice Lake, 12% on Zen 3) or a table a lane (free, but filling it costs more than it saves past 16). Open for the core's whole batches: the bound is half a vector a card, 7% of evaluation at 100 transistors, 2% at 1,000, under 0.2% at 10,000 with four cards; about 12% for 30 geometries among 1,000. After branch `kernel-rows`. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-28.** Built (DECISIONS UC2): [kernel-many-cards](#kernel-many-cards-one-vector-over-transistors-of-several-cards-taken). In the core the table is by lane for whole batches too, where their cards are smaller than a vector.

### r5-eval-K3 Partials by greedy vertex elimination: TAKEN

- **What it is.** Form the Jacobian by eliminating vertices of the linearised graph in Markowitz order, not by forward lanes. Each operation gives edges weighted by local partials. Remove the inner vertex with the least (in-degree x out-degree), adding path products, until only inputs and outputs remain; hash-cons the products. A select's edge is `c ? w : 0`, kept outermost so a dead arm never reaches a sum.
- **Reasoning.** 1,916 operations fall to 1,592 on BSIM4 (94 to 78 ns) and 4,479 to 3,322 on PSP103. The published basis is Markowitz elimination at 1.12x the optimum on average against 1.63x for forward mode. Counts carry over to any machine; the time is measured on one.
- **What it assumed.** The graph is straight-line. Applies only behind K1.
- **Lesson.** FIDELITY's W11 already asked for "symbolic derivatives in place of full dual lanes" and priced it at nothing separate; ESpice's N5 concluded that no derivative sparsity was left. Both looked inside forward mode.
- **What would improve or reopen it.** Greedy is 12% from optimal on average, so a better order is worth at most a few ns. Not worth a round now.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); [arXiv 2605.24280](https://arxiv.org/pdf/2605.24280); example [`vertex_elimination.py`](../examples/vertex_elimination.py).
- **Best number.** 94 to 78 ns (prototype). **Where:** PLAN 1A; VerA fork.

**2026-12-22, campaign (machine).** Take. Partials are 841 of the kernel's 1,714 operations (count). What a better order than greedy could still give is about 6% of the operations (published: 12% from the best on average, on the partials alone). Not now. On a card the same 6% of an evaluation launch: 5 us of 91 at 163,840 instances, nothing below 16,384, where a launch is flat. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-K4 DC kernel without charges: TAKEN

- **What it is.** A second body with currents and conductances only, for operating points and sweeps. The same graph with charge outputs dropped, so everything only they need disappears. ngspice does it through `ChargeComputationNeeded`.
- **Reasoning.** 78 to 51 ns (prototype). The operating point and both sweeps read no charge, yet the core computed them.
- **What it assumed.** Nothing asks for a charge at DC. A transient that starts from the point needs one evaluation with charges.
- **Lesson.** `main` still evaluates charges at DC; ngspice has skipped them for decades.
- **What would improve or reopen it.** None needed.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go); code on branch `vera`: `linearize_static`, `Stage.static`.
- **Best number.** 78 to 51 ns (prototype). **Where:** PLAN 1A; branch `vera`.

**2026-12-22, campaign (machine).** Take. Built. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-K5 Table-free `exp` and `log` from IEEE operations and FMA: TAKEN

- **What it is.** Taylor exp to degree 13 and fdlibm's log, in vectors, no table, no branch. `exp`: split off `k ln 2` in two parts, a degree-13 polynomial on |r| <= 0.347, the exponent added in two halves. `log`: fdlibm's reduction to [sqrt(1/2), sqrt 2) and its degree-14 kernel, special cases by select.
- **Reasoning.** Worst 1.01 and 0.78 ulp seen. Widths 1, 2, 4 and 8 give the same bits, because every operation is IEEE and nothing is gathered. A table would need a gather a lane, slow on Zen 4. The Zig kernel takes 86, 100, 194 and 418 ns a transistor at widths 8, 4, 2 and 1.
- **What it assumed.** A target with FMA. Without it `@mulAdd` is a library call: ESpice measured 151 ns for one `exp`.
- **Lesson.** The clamp by `min` and `max` turns NaN into a number, which is how r5-check-NaN arose. ESpice's M5 bounded all vector calls at 6.5% of a run because it kept the calls.
- **What would improve or reopen it.** PSP103 and other models need `tanh`, `atan` or `expm1` in the same form (r3-T2).
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); example [`kernel_lanes.zig`](../examples/kernel_lanes.zig).
- **Best number.** `exp` 9.4 and `log` 6.6 of 76.5 ns (prototype). **Where:** PLAN 1A; VerA fork, `Straight.exp`, `Straight.log`.

**2026-12-22, campaign (machine).** Take. 14 exp and 8 log a transistor, about a quarter of the arithmetic (count). Built. No table on either path. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-K6 Run-time code generator for unseen shapes: DISCARDED

- **What it is.** Emit the straight-line kernel in memory for a card no built shape admits. The same graph, then a one-pass linear scan register allocator writing AVX code directly. No compiler at run time.
- **Reasoning.** The prototype's code runs at 83 ns against gcc's 77, so quality is not the obstacle. It was made conditional: build it only if shapes built ahead miss real cards. Nobody has counted shapes on a real library. The Python passes take about 40 ms a shape; "well under a millisecond compiled" is argued.
- **What it assumed.** Real libraries need few shapes. The evidence is three cards.
- **Lesson.** The condition was set and then left without an owner: no plan item counts the shapes.
- **What would improve or reopen it.** Cheapest test: run `writeShape` over every bin of one open library (sky130, PTM families) and count distinct flag sets and 0/±1 patterns. Under about 10 flag shapes, build ahead; above, build K6. Kill: the flags-only tier (107 ns) covers all.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r5 evaluation, 5. Not settled](../sources/r5/evaluation/REPORT.md#5-not-settled).
- **Best number.** 83 against 77 ns (prototype). **Where:** none.

**2026-12-22, campaign (machine).** Discard. 798 bins of SkyWater's 130 nm library: 1 set of flags, 39 patterns of zeros and ones (count). Read from the cards, one corner. One shape for the whole library could fold 63 of the 85 values a bin could. Processor: closed, counted: one flags kernel serves the library, against its line of ten. Card: closed, counted: the same one shape, built ahead as machine code. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-flags Flags-only tier of kernels: TAKEN

- **What it is.** A kernel that serves every card with the same flags, without folding its zeros and ones. As K1, but only branch decisions are fixed; card values stay data. It is the fallback between a full shape and VerA's path.
- **Reasoning.** 107 ns against 78 for the full shape (prototype): 37% slower, still 8x faster than VerA. It covers the bins of one model card, which differ in values.
- **What it assumed.** Same as K1.
- **What would improve or reopen it.** None; its use is decided by the shape count (r5-eval-K6).
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); code on branch `vera`: `build/shapes.zig`, the `_flags` shapes.
- **Best number.** 107 ns (prototype). **Where:** PLAN 1A; branch `vera`.

**2026-12-22, campaign (machine).** Take. Serves all 798 bins of SkyWater's 130 nm library (count). Built, and enough for that library: see r5-eval-K6. *Corrected 2026-12-23:* the count was of the cards' flag sets, one, and not of the built kernels, none of which has that set ([kernel-real-cards](#kernel-real-cards-kernels-for-the-cards-of-a-real-process-taken)). [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-every Fold every card value: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted and priced: the same 5% of operations, 0.8 to 0.9% of the loop, for one compiled kernel a model card. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** One kernel a card, all 288 constants inlined. As K1 with no table at all.
- **Reasoning.** 1,515 operations against 1,592: 5%, for one compiled kernel a card and no mixed vectors.
- **What it assumed.** Counts; holds on any machine.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go).
- **Best number.** 5% of operations (count). **Where:** none.

### r5-eval-const Card as a compile-time constant in VerA's code: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it hands VerA's branching source to the compiler with the card known; what may be folded is decided by the same IEEE rules, and the card runs the straight-line kernel, folded before the compiler sees it.

- **What it is.** Instantiate VerA's generated Zig with the card known to the compiler. Pass the prepared `Model` as a `comptime` value and let LLVM fold it.
- **Reasoning.** 660 ns either way. Strict floating point may not fold `x*0`, and the flag branches predict well, so nothing disappears.
- **What it assumed.** Nothing about cost: it is a property of IEEE rules. Holds.
- **Lesson.** Specialisation has to happen where the algebra is allowed, in the model compiler.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).
- **Best number.** 0% (prototype). **Where:** none.

### r5-eval-GaC `G + αC` formed in the kernel: DISCARDED

- **What it is.** Output the companion matrix entries instead of separate conductances and capacitances. Pass α (1/h times the method's coefficient) as an input and return 3 currents, 3 charges and 9 matrix entries: 15 outputs, not 24.
- **Reasoning.** 3 ns more in the kernel for nine fewer columns (prototype count). It was made conditional on assembly still showing after K1. There is a conflict no source states: first-order replay needs `C` alone to replay `q = q_ref + C dv`, and a skipped device's merged entry is wrong as soon as α changes. So it fits only circuits where replay is off, or steps of constant α.
- **What it assumed.** Assembly is a visible share. With source elimination it is 0.14 ms of a run (prototype).
- **Lesson.** Two survivors of one round were not checked against each other.
- **What would improve or reopen it.** Only for busy circuits with replay off. Kill: under 3% of a busy 10k transient.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r5 timeloop, 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay).
- **Best number.** 24 to 15 outputs, +3 ns (prototype). **Where:** none.

**2026-12-22, campaign (machine).** Discard. 5 fewer outputs of 19; about 1% of a run once cm-groups stands. Processor: closed, priced: a third of the matrix's terms, some 1.5 ns of 130 a transistor after cm-groups; replay and kept models need C alone. Card: closed, priced: 1 of 19 lists of 27 launches, and the resident loop keeps G and C a step. [report](../../../research/campaign/machine/REPORT.md)

### r5-check-NaN One finiteness test on the gathered voltages: TAKEN

- **What it is.** Refuse an iterate with a non-finite terminal voltage, because the kernel can turn it into a finite current. After the gather, one vector comparison `|v| < inf` a block, folded into the lane's refusal flag; or, as VerA's fork does, a select that makes every current NaN.
- **Reasoning.** The check found a NaN gate voltage giving 6.0e-13 A where VerA returns NaN (measured). A comparison with NaN is false and `exp` clamps by min and max. The core could then accept a broken iterate. Dead arms are not the problem: the select drops them, and no neighbour changed in 9 bad-input tests.
- **What it assumed.** Straight-line kernels only.
- **Lesson.** The author's tests held no NaN input. Any if-converted code needs NaN, infinity and signed-zero inputs in its oracle.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 check, 6. Evaluation K1](../sources/r5/check/REPORT.md#6-evaluation-k1); fork: "A voltage that is not finite makes every current NaN"; test in `tests/kernels.zig` on branch `vera`.
- **Best number.** no cost measured. **Where:** PLAN 1A kill line; branch `vera`.

**2026-12-22, campaign (machine).** Take. Built: a voltage that is not finite makes every current NaN, tested in tests/kernels.zig on `main`. [report](../../../research/campaign/machine/REPORT.md)

### r5-check-oracle Absolute floors in the kernel's oracle: TAKEN

- **What it is.** Compare within 1e-9 with floors, and skip conductance noise at vds near 0. Relative tolerance 1e-9 on currents, charges, conductances and 1e-6 on capacitances, with floors of about 1e-18 A and 1e-15 S.
- **Reasoning.** Between vds of 1e-15 and 1e-5 V the current differs by 1.5e-20 A and the conductance is rounding noise in both codes, up to 22% off its value at zero. A purely relative test would fail a correct kernel.
- **What it assumed.** BSIM4.
- **Lesson.** An oracle must know where its reference is noise.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 check, 6. Evaluation K1](../sources/r5/check/REPORT.md#6-evaluation-k1); `tests/kernels.zig` on branch `vera`.
- **Best number.** none. **Where:** branch `vera`.

**2026-12-22, campaign (machine).** Take. Built: the floors are in tests/kernels.zig on `main`. [report](../../../research/campaign/machine/REPORT.md)

### r5-check-denormal Kernel slows 2 to 3x at tens of volts: DISCARDED

- **What it is.** At ±40 V the kernel takes 161 ns and at ±1 kV 250 ns, probably subnormal numbers. Set flush-to-zero in workers, or clamp the leaves of `exp` so that products stay normal.
- **Reasoning.** Measured: 75 ns up to ±4 V, 161 at ±40 V, 250 at ±1 kV. The cause is argued. Only wild first iterates reach it, so it costs nothing in the 13 cases.
- **What it assumed.** Low-voltage logic. Power devices work at tens to hundreds of volts, where this is the normal state.
- **Lesson.** A slow path on one case set can be the common path on another.
- **What would improve or reopen it.** Rerun `cover.c` with flush-to-zero set. If it returns to 75 ns the cause is proven; then check that no published bit moves.
- **Evidence.** [r5 check, 6. Evaluation K1](../sources/r5/check/REPORT.md#6-evaluation-k1).
- **Best number.** 161 to 250 ns against 75 (measured). **Where:** none.

**2026-12-22, campaign (machine).** Discard. X0.98 to 1.02 with subnormals flushed, at 1.2 to 1,000 V (timed). The 161 and 250 ns were the C prototype's; the kernel built today does not show them. Processor: closed, timed: no slowdown up to 1,000 V on Granite Rapids, Ice Lake and Zen 4; flushing moves no output. Card: closed: a card computes f64 subnormals at full speed. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-PSP Kernels for PSP103 and other models: TAKEN (fast enough; waits for request 48 to VerA)

**2026-12-23, built, waiting for the lead.** Finite at every point; c6288 on one core 0.30 and 0.31 of the time (17 s, 8.8 times ngspice 47 in the same turn). The NaN came from a limit on how many regions a value is followed in, not from the products request 48 names. Two parts of the line are missed: at 22 of 28 disputed points VerA's own evaluation is nearer to ngspice (1e-20 A; against 60 digits neither is better), and the library's build time (DECISIONS VK11).

**2026-12-23, the other models, each with its default card, asked of `vera --kernel`.** A kernel comes for a line of `shapes.zig` today: PSP103T, PSP104, PSP104T, JUNCAP200, VBIC 1.3 4T, BSIM1, the JFETs, MES, HFET2, the diode; generated, not judged. *BSIM-BULK, BSIM-CMG, BSIM-IMG, BSIM-SOI, HiSIM-HV, HiSIM-SOI, HiSIM-SOTB, ASM-HEMT and MVSG* are refused because the card ties an internal node to ground (temperature, noise, NQS or traps) and the kernel keeps that branch's current as an unknown; BSIM-BULK, BSIM-CMG, BSIM-SOI, HiSIM-HV, HiSIM-SOI and HiSIM-SOTB also keep a branch between two nodes. Tying a node to ground would be one change in VerA's `planNet`. The core maps none of these nine yet either (`unmapped`, `build/models.zig`). HiSIM2 is refused for a branch current too: not looked into. *Loops whose count follows the bias forbid it* in HiSIM2, HiSIM-HV and HiSIM-SOI (the surface potential's Newton) and HICUM L2 (its transit charge); also in LTRA, TXL, the coupled lines and the table sources. The loops of BSIM4, BSIM-BULK, HiSIM-SOTB, L-UTSOI and the PSPs count fingers, which the card fixes. Read from the sources, not from a refusal: no model reached that check.

**2026-12-23, what it costs us.** On the one public benchmark, VACASK's multiplier c6288 with 10,112 PSP103 transistors, one core: 50.9 s ours, 79.8 VACASK, 102.3 ngspice's head. Twice ngspice, where BSIM4 at that size gives 11 to 41 times (the same against 47, with others' builds beside it: 58.6, 116.8 and 149.4 s, 2.6 times); evaluation is 77% of the run, one transistor at a time and none skipped. [rivals](../../../research/rivals/README.md).

**2026-12-22, campaign, both paths.** The reason that commit 0c32a9e did not give is in DECISIONS VK7: a root of a negative number in an arm that a product switches off. Its time passes the line. Nothing is left to test here until VerA follows liveness through products (request 48); then the 5,000 points decide.

- **What it is.** The same compilation on PSP103, HiSIM, BSIM-CMG and the rest. PSP103's defaults compile to 3,322 operations; the reader is the same. BSIM4 with gate leakage and resistances (PTM 45 nm, 7 free nodes) takes 136 ns.
- **Reasoning.** PSP103 took 164 ns against VerA's 1,450 (prototype, defaults). Branch `vera` had PSP103 shapes and removed them: "PSP103 keeps VerA's evaluation" (0c32a9e). No reason is recorded there. The known numerical fact is that conductances differ by 5e-8 on 8% of points, where VerA itself is off by 2e-8.
- **What it assumed.** BSIM4 is the model that matters. True of the 13 cases, not of current foundry kits.
- **Lesson.** A removal without its reason in the message has to be investigated again.
- **What would improve or reopen it.** Ask the `vera` builder why, then time PSP103's kernel in the core on a chain; kill over 250 ns. Models with loops that depend on the bias cannot be converted; BSIM4 and PSP103 have none, the others were not checked.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [r5 evaluation, 5. Not settled](../sources/r5/evaluation/REPORT.md#5-not-settled).
- **Best number.** 164 against 1,450 ns (prototype). **Where:** removed on branch `vera`.

**2026-12-22, campaign (machine).** Not now. With the kernel builder: PSP103's partials are NaN in the generated kernel (VK7). [report](../../../research/campaign/machine/REPORT.md)

### r4-width8 Width 8 as the default lane width: OPEN

- **What it is.** 512-bit vectors everywhere, or a width a kernel. The machine file holds one width a kernel. LLVM prefers 256-bit vectors on this Xeon, so `suggestVectorLength` says 4.
- **Reasoning.** Round 4 killed width 8 as a default: 1.24x on arithmetic, 1.04x on an `exp` body, 0.81 to 0.91x on a body with scalar `log1p`; nothing over width 4 on VerA's code. On the straight-line kernel width 8 wins clearly: 80.5 against 143.4 ns on Zen 4 and 86 against 100 for the Zig kernel here.
- **What it assumed.** Bodies with scalar calls and 4-lane duals. The rule "a width a kernel, measured" stands; the statement "8 buys nothing" does not hold for K1.
- **Lesson.** A verdict about a body was repeated as one about the hardware.
- **What would improve or reopen it.** Calibrate the kernels' widths on each host. No other test.
- **Evidence.** [r4 models, 4.2 Vector](../sources/r4/models/REPORT.md#42-vector-width), [r5 real-core batch, The BSIM4 kernel](../sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median), [r4 audit, Changes](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified).
- **Best number.** 80.5 against 143.4 ns on Zen 4 (measured). **Where:** `exec.Width`, machine file.

### es12-basis Branch voltages as the independent variables: TAKEN

- **What it is.** Differentiate by vds, vgs, vbs instead of four node voltages. The fourth row and column are minus the sums of the others.
- **Reasoning.** ESpice wrote "not requested": on AVX2 three lanes cost what four do. In a kernel with one instance a lane, one input fewer removes operations and columns: 9 conductances and 9 capacitances instead of 32. It also conserves charge and current by construction.
- **What it assumed.** The derivative on the SIMD axis. Reversed by putting instances there.
- **Lesson.** A verdict tied to one data layout outlived the layout.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, 3. The dual](../sources/espice/12-math-and-contract.md#3-the-dual-numbers), [r5 evaluation, 3. K1 to K5](../sources/r5/evaluation/REPORT.md#3-k1-to-k5-how-to-build-it); example [`root_staging.py`](../examples/root_staging.py).
- **Best number.** 24 outputs instead of 142 (count). **Where:** PLAN 1A; branch `vera`, `K.reference`.

**2026-12-22, campaign (machine).** Take. Built: the kernel works against the source and stages 19 outputs. [report](../../../research/campaign/machine/REPORT.md)

### es-N5 Drop derivative lanes that are zero: TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (linear: planned). Done in VerA and in `src/device/model/family.zig`; the straight-line kernels have no lanes to drop.

- **What it is.** Type each value by the unknowns it depends on. VerA's masks give BSIM4 11 lanes, never more than 5 a value.
- **Reasoning.** Already done in VerA and in the core's `Family`. Its padding to powers of two makes three lanes cost what four do.
- **What it assumed.** Forward mode.
- **What would improve or reopen it.** None; vertex elimination needs no lanes.
- **Evidence.** [ESpice 12, 3. The dual](../sources/espice/12-math-and-contract.md#3-the-dual-numbers), [device interface, 3. Scalar](../../DEVICE_INTERFACE.md#3-scalar-families).
- **Best number.** none. **Where:** `src/device/model/family.zig`.

### es12-hoist Hoist card-only loops and arithmetic to set-up: TAKEN

- **What it is.** Move everything that does not depend on the bias out of the evaluation. BSIM4's `mtrlMod` loop runs up to five `exp`, `log` and divides on card values only.
- **Reasoning.** VerA already hoists almost all: 39 of 1,228 value operations are recomputed, 3%. The kernel's set-up program takes the rest, loops included since they run on constants.
- **What it assumed.** Holds.
- **Lesson.** A plausible lever measured at 3%: "bias-independent work is not the problem".
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [ESpice 12, VerA](../sources/espice/12-math-and-contract.md#vera).
- **Best number.** 3% of value operations (count). **Where:** PLAN 1A.

**2026-12-22, campaign (machine).** Take. Built: 259 constants a card, set up once. [report](../../../research/campaign/machine/REPORT.md)

### r5-eval-reverse Reverse mode for the partials: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: 2,136 operations against 1,515 on any machine, and it removes no dependent round.

- **What it is.** One backward sweep an output. Six outputs and three inputs: reverse mode pays when outputs are few and inputs many.
- **Reasoning.** 2,136 operations against 1,845 forward and 1,515 eliminated. ESpice discarded it by argument (a four-lane multiply is one micro-operation); the count now settles it.
- **What it assumed.** A MOS with 3 free inputs. A model with many inputs and one output, or parameter sensitivities (V-dfdp), turns it round.
- **What would improve or reopen it.** `df/dp` for sensitivity: there reverse mode is the right start.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [ESpice 12, Closed leads](../sources/espice/12-math-and-contract.md#closed-leads).
- **Best number.** 2,136 against 1,515 operations (count). **Where:** none.

### r5-eval-limit Branch-free limiting around the kernel: TAKEN

- **What it is.** `fetlim`, `limvds` and `pnjlim` as selects, in the same vector loop as the kernel. One loop per block of 8: gather by index, limit against the previous point, evaluate, carry the currents back to the iterate, store 24 columns.
- **Reasoning.** Everything but the kernel costs 8 to 9 ns a transistor, so a whole device stage is 86 to 97 ns from 8 devices up, and 694 ns a call for 1 to 8 (prototype). In the core `limit` was scalar and 1.6% of instructions; beside a 78 ns kernel a scalar limiter would show.
- **What it assumed.** BSIM4's three limiters.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 evaluation, 1. Where](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), [r5 loop audit, 2. Heavy](../sources/r5/audit-loops/REPORT.md#2-heavy-functions-and-their-shares); fork: `limit` body in `docs/host/kernels.md`.
- **Best number.** 8 to 9 ns around the kernel (prototype). **Where:** PLAN 1A; branch `vera`.

**2026-12-22, campaign (machine).** Take. Limit 6 to 10 ns, gather 1.4 to 2.5, carry 2 to 3 (in core, runners). Built as passes over a chunk, not as one loop a block. One loop a block was timed here: 0.4 to 5% slower. Leave it. [report](../../../research/campaign/machine/REPORT.md)

### cm-tied A shape for transistors whose bulk is their source: TAKEN (small; the kernel builder's)

**2026-12-22, campaign, both paths.** Timed at last: 89.9 ns a transistor becomes 83.8 with bulk tied to source, 70.8 with Vds in the usual sense too; all eleven outputs it keeps have the same bits. 62 to 100% of the transistors of the cases are tied. With blocks chosen as they come, evaluation falls by 11 to 14% on chains and wired chains, 8 to 10% on logic and SRAM: at its line of 10%, not far over it. It also stages 11 outputs in place of 19, which assembly gains by and this does not count. With skipping (ce-budget) the share of evaluation falls, and this with it. [times](../../../research/campaign/last/logs/tied.txt).

- **What it is.** 62 to 100% of the transistors in our decks have vbs = 0. With vb = vs put in, 7% of the kernel's operations go; with Vds of the usual sign as well, 25% and 11 outputs instead of 19.
- **Reasoning.** Counted only. Awake transistors have Vds in the usual sense 61 to 88% of the time, and a block of eight tied and forward occurs in 24 to 50% of awake blocks. So the bound is about 14% of evaluation with lists sorted by sign, some 5% without.
- **What would improve or reopen it.** A design bound by evaluation. VerA can make it by merging the bulk into the source in the shape file; a kernel generated for two directions would eliminate better than this count, which only drops operations. Kill under 10% of the kernel.
- **On a card.** The same 14% of an evaluation launch above 16,384 instances; nothing below.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).

### dev-chain-bound What holds the BSIM4 kernel on one core, its chain of results: DISCARDED as a matter of data or fetch

- **The question.** The kernel retires 1.7 instructions a cycle where the solver's loops reach 3. Instruction fetch (a long straight body), data, or dependence?
- **Measured** (`hw.py`, Ryzen 9 3950X, three circuits). Data is there: 6 to 9 misses of L1 a thousand instructions, 0.4 to 1.5 of L2. Fetch was my first guess and is refuted: the front end does not wait. What is left is the chain, in which each result needs the one before, with some 75 divides.
- **What follows.** Laying out its data better gives nothing. Fewer evaluations, more cores or a card do.
- **What would improve or reopen it.** Divides taken out of the longest chain, or two packs of transistors interleaved in one body; neither was tried, and 16 vector registers speak against the second on AVX2.
- **Evidence.** `research/audit/hw.py`.

### kernel-real-cards Kernels for the cards of a real process: TAKEN

- **What it is.** Every shape built here is of the bench's cards or of PTM 45 nm HP. A user brings a foundry's.
- **Asked of the core, card by card** (`research/kernels/which.py`, SkyWater's 130 nm process, typical corner, 921 transistor cards of 25 types). First: none of them loads. `models/bsim4va.va` declares ranges that a foundry's cards do not keep, `binunit` 0 to 1 for a start, and VerA refuses a card outside one ([request 57](../../REQUESTS.md)). ngspice 47 runs them. Then, with the ranges taken out of a throwaway copy of the model: none gets a kernel.
- **What keeps them out**, as the fewest parameters that must go before a built kernel takes the card, one card of each of the 25 types: `ngate` (a depleted gate) on 24; `a2` and `beta0` (impact ionisation) on 23; `rbodymod=1` (three nodes inside), `tnoimod=1` and `mjs` (a junction's grading other than one half) on 21, all but the old memory cells; `agidl` on 10, most p types and the n types of 5 V; `fprout` on 7, most of them of 3.3 V and up; `vtl` and `pdits` on 4 each; `rgatemod=3` on the 4 radio types; `mobmod=1` on the 4 old memory cells. Left out: `toxe`, `cjs`, `cjsws` and `cjswgs`, which the script reads as zero where a type has no typical-corner file.
- **The coverage circuits.** Every BSIM4 card in the 65 decks that could be written has a kernel, 22 circuits the bench's and `logic_1k_resistive` its own: they all carry our bench card. PSP103 (VK7), the bipolars, MOS1, JFET, VDMOS, SOI, diodes and controlled sources have none.
- **Lesson.** "Serves all bins" was a count of the cards' flags and stood in the index for a day as a count of what the core does. Ask the core.
- **What it would take.** The ranges first. Then flags-only shapes, estimated at three: a 1.8 V n, a 5 V n and a p. With their inner nodes such cards need HF12 for the held factor, which they have.
- **Built, 2026-12-24.** The model refuses what Berkeley's C calls fatal and nothing else (M14), and every card loads. Two flags-only shapes, an n and a p of 1.8 V, take 635 of the 921 cards at `tnoimod = 0`; two more that fold zeros and ones take 159 of those and 5% off a run. With the n of 5 V it would be 723: three shapes do not reach nine tenths, as the line asked, but the types the standard cells use are served.
- **By value** (`research/kernels/values.py`, logs `sky130-values-47.txt` and `sky130-values-45.2.txt`): the kit has 924 typical cards, 6 of them BSIM3. Of the 918, at 24 biases each, 848 agreed at once with ngspice 47 and 45.2 in current, conductance and capacitance. The rest found four wrong equations in the model file, mended since (DECISIONS M14); now 874 agree, 39 with `vtl` are up to 0.77% off in one conductance, where ngspice's is not the slope of its own current and ours is, and 5 of the 16 V n agree with 45.2 one bias at a time. (The message of commit 8e4752b4 says 72 off; it was 70.)
- **Against ngspice 47** (log `sky130-against-ngspice.txt`), its fastest solver over the core, with the kit's cards and with ours: `logic_1k` 4.67 and 7.55 at one core, 5.28 and 5.90 at four; `logic_10k` 17.5 and 41.3 at one, 33.1 and 68.1 at four.
- **`tnoimod`.** At 1, as the kit has it, the model file keeps a drain and a source node for the channel's noise, five nodes inside in place of three; ngspice makes them only for a noise analysis. Who builds the circuit sets 0 where none is asked for. Closed inside the transistor with the rest and with kernels of their own they still cost 1.32 and 1.37 at one core and 1.23 and 1.41 at four (`logic_1k`, `logic_10k`; log `noise-nodes.txt`), where 1.03 was the line: the core is to drop them itself, not built yet.
- **Lesson.** ngspice 47 reads `ngate=1e+23` as a hair above 1e23, takes it for a number per cubic metre and makes it 1e17; `1.0e+23`, the kit's spelling, it reads as written. A deck written by a program moved five inverters by 0.8 mV at the same points and iterations, which counts alone had passed. Compare volts.

### kernel-bipolar Kernels for the Gummel-Poon bipolar: TAKEN

- **What it is.** Eight more shapes of `build/shapes.zig`. The generator had refused the model with "its reference terminal is tied to ground", whichever terminal it was measured from.
- **What stood in the way.** The excess-phase filter's two nodes were measured from ground; a kernel knows differences from one reference and no ground. Measured from the substrate they are the same filter: each of its nodes balances alone, so it sends nothing into the substrate. Tying the unused nodes to the emitter, the collector or a node inside did not help, only what the filter itself is measured from. Then one condition asked a voltage before the card.
- **Shapes split where a card fixes a whole exponent or an arm:** `mjs` 0 or given, `ikf`, the leakages, `tf`, each resistance. The generator names the first difference it meets, so two cards of one shape must agree in all of these.
- **Measured.** 365 to 49 ns an evaluation on 1,002 transistors of one card, 73 on 148 of two, 103 on 14, 156 to 278 where one or two transistors fill one lane of four. So a small circuit of ten cards keeps about a third of the gain a large one has.
- **Missed.** The same steps, on one oscillator, and iterations within 1%, on one sweep and one operating point, all three by rounding (moving a card's value by 1e-14 moves them as far without a kernel); the library's compile time, by 3 s of 30; the 1.5 times ngspice I expected (1.0).
- **Lesson.** A fact about every kernel ("kernels are made of gated models alone") was written as a shortcut in the wave order's admission; the first other kernel made it false, and bipolar sweeps five times slower. Look for what the code concludes from a thing being there.
- **Not clean.** `vreg` and `gilbert_mixer` are held-out circuits, and the line and two shapes were made with them in view.
- **Lesson.** A kernel's other cost is what the core stores for it: see `reference-entries`, without which two of five times were missed.
- **On a card.** The same shapes; not timed.
- **Evidence.** [DECISIONS VK12](../../DECISIONS.md).

### reference-entries The reference's row and column only where the model has them: TAKEN

- **What it is.** A kernel stages nothing for its reference (VK3) and the core restored every entry of its row and column as minus the sum of the others'. For BSIM4 without inner nodes all of those exist. For a bipolar measured from its emitter, which stands behind a resistance, only the inner emitter's row and the emitter's own do; the rest were zeros, stored, added and eliminated.
- **How.** The model's own patterns say which exist, two masks a plane in the layout record; one test where an output is placed.
- **Measured.** 0.78 to 0.87 of the time on bipolar decks beyond what the kernel gave, 0.97 on BSIM4 with resistive ends.
- **On a card.** Fewer entries in the same launches; not timed.
- **Evidence.** [DECISIONS VK13](../../DECISIONS.md).

### kernel-diode Kernels for the junction diode: TAKEN

- **What it is.** Five shapes; the generator took the model as it stands.
- **Measured.** `charge_pump` (11 of one card) 0.77, `linear_supply` (5 of two) 0.80, one or two diodes among other devices 0.92 to 0.98; within 7.9e-14 of VerA's own at 5,260 points a shape.
- **What went wrong on the way.** One diode gained nothing, so two shapes were left out and a held-out deck came out 4% slower. The cause was no property of the diode: see `kernel-one`, after which both went in.
- **Lesson.** Points within a supply's range do not reach a 10 V breakdown: a card of the suite has to bring the arm to the points.
- **On a card.** The same shapes; not timed.
- **Evidence.** [DECISIONS VK14](../../DECISIONS.md).

### kernel-one A chunk of one element at width 1: TAKEN

- **What it is.** A kernel runs whole vectors and fills the last with copies. For one device that is a pair, written as single values and read back as a vector, which waits until the stores have left the store buffer (that this is the cause is inferred from `w2` gaining nothing and `w1` 15%, not counted).
- **Measured.** 0.86 to 0.90 where a card has one device; the same bytes on 157 decks. So a small circuit of many cards gains most.
- **Tried first and not taken:** the same choice for a lone element behind whole vectors. It slowed two transistors by 4%, whose path is another; not understood.
- **On a card.** Does not apply.
- **Evidence.** [DECISIONS VK15](../../DECISIONS.md).

### kernel-old-mos Kernels for MOS1, MOS2 and MOS3: TAKEN

- **What it is.** Eight shapes. The generator took MOS2 and MOS3 as they stand once their charges were kept by the model (M6), and MOS1 but for its limiter, whose threshold is the last solve's; the model limits for it.
- **Measured.** 0.40 to 0.50 of the time where a card has a dozen transistors or more, 0.62 to 0.86 on small circuits, within 1e-12 of VerA's own from kept state on.
- **What went wrong on the way.** The first times were better and worthless: the rule that bounds a step counted charge sites, a kernel has other ones, and only the body's charge was tested. Rejected steps fell on every deck, always down; that gave it away. The assertion against it stood in the code, and a released build has none.
- **Lesson.** A direction is no rounding. Counts that move the same way on every deck have a cause.
- **Lesson.** Run what a branch brings once in a Debug build, over decks and not only tests.
- **Open.** Which bound is right for these models, each gate charge (ngspice) or each node's (BSIM4's rule): errors 0.96 of the first's in the mean, on seven decks.
- **On a card.** The same shapes; not timed.
- **Evidence.** [DECISIONS VK17](../../DECISIONS.md).

### kernel-soi Kernels for BSIMSOI's dynamically depleted transistor: TAKEN

- **What it is.** Two shapes of `b3soidd`, floating body, an n and a p, each on two cards.
- **Measured.** `soi_ring`, 1,002 transistors, 0.273 of its time on one core and its operating point 0.317; the same points and errors on eight grids.
- **What went wrong on the way.** VerA refused it: "its reference terminal is tied to ground". That read like a limit of the generator, and was the model's own form: five charges, each from its node to ground. They sum to zero, so four against the source say the same.
- **Lesson.** When a generator refuses a model, compare the model's lines with one it takes before asking for a change of the generator.
- **At vds of 0** model and kernel are both 4.6e-5 off the limit of the capacitances, neither nearer: the formulas lose the digits.
- **On a card.** The same shapes; not timed.
- **Evidence.** [DECISIONS VK18](../../DECISIONS.md).

### kernel-many-cards One vector over transistors of several cards: TAKEN

- **What it is.** A batch is one card, and with the old levels every width and length is one. A kernel reads its card from a table; with the table by lane, transistors of one shape and different sizes share a vector.
- **Why.** `ab_integ`: 31 transistors, 19 cards, 232 ns each; `nand`, 25 on fewer, 124. Small analogue circuits all look like the first.
- **Counted** over 140 circuits of the coverage table (vectors of four, 25 December 2026): empty lanes 2% in the median circuit, a third and more in 36. BSIM4 11 of 81, bipolar 7 of 14, old MOS and JFET 13 of 35. It is the small circuit's loss, and that of `jge` (49%), `rich3` (47%), `arom` (43%), `ab_integ` and `ab_opamp` (59%); `add32`, `sram`, `sqrt` and `mux8` have 0 to 13%. If a vector took every size of a model, 2% would stay empty in the median of the old levels.
- **Price.** At best 0.40 of the time on `ab_integ` for today's 0.69 (estimated).
- **What it takes.** Batches of a shape instead of a card in the library's call, or one run over many batches with gathered tables. `r5-eval-K2` measured the second on BSIM4 as free.
- **Measured** (25 December 2026, `lead-mixed`): the last transistors of each card joined with the next card's of the same kernel, one table a lane made for each vector. `jge`, 128 cards and vectors 51% full: the same bits, 1.000 of the time.
- **Why it was closed.** The table by lane, made anew for each vector, eats what the fuller vector saves. `r5-eval-K2`'s free table was one that stood. Named as what would reopen it: tables kept between iterations, or cards that differ in few entries.
- **Reopened, 28 December 2026,** by circuits with a card a transistor, and by both of those. Sizes of one `.model` differ in 12 to 40 of BSIM4's 234 constants, so only those are written, four rows turned to columns: 5% of the instructions of `logic_10k` with 9,732 cards. A batch of up to 32 transistors keeps its tables. And the cards share a batch, which the first build had left: with a batch a card
  every walk of the engine is as long as there are cards, 3.3 of the 11.9 G that the unlike circuit cost above the alike one in one function alone.
- **Counted.** Unlike clock trees 0.12 of the instructions, `logic_10k` 0.27, 61 of 156 circuits of the coverage table less, 44 of the 88 under three times ngspice among them. By the clock: `jge` 0.672, `ab_integ` 0.625, `opamp_two_stage` 0.559, `logic_10k` 0.226; `hussamp` and `latch`, which join nothing or little, 1.003 and 0.975, once two rooms had left the stack of every deck.
- **Lesson.** The first count of what an unlike card costs looked at the kernel alone. The loops over batches were half of it.
- **Same bits:** each lane computes with its own card's numbers, and whatever has an order still goes card by card (DECISIONS UC2).
- **Nodes inside** (28 December 2026, DECISIONS UC3). SkyWater's cards and the bipolars had stayed apart, for a joint batch numbered its inner nodes card by card and seven places take them as one run. Numbered by batch they join: `logic_1k` with a width a transistor 0.199 of the time, `logic_10k` 0.326. There last bits move; twelve unlike decks in pairs against a careful run are no further off. It took code out, so the bytes had been bought with more code, not less.
- **On a card.** A launch a card is dear; one over many cards would help there first.

### replay-inner Replay for a transistor with a drain and a source node inside: TAKEN

- **What it is.** Replay (`ce-budget`) keeps a transistor's last linear model over three directions, drain, gate and bulk against the source. A card with `rdsmod=1` has five.
- **What it takes.** Written out under [held-internal](06c-linear-solver-reuse-solve-sweeps.md#held-internal-a-devices-internal-nodes-in-the-held-matrix-taken): five directions as a second value of the shape in `budget.zig`, `blocks.zig`, `replay.zig`, `replayed.zig` and `kept_shape.zig`, 50 kept partials for 18, a block of 36 entries for 16, and the settings judged again on unseen circuits. The proof stands.
- **Price.** At best 17% of a run of `logic_10k` with such cards, once they have a kernel (estimated).
- **Not now**, the lead's word of 2026-12-23. Most cards of a real process keep three nodes inside (`rbodymod=1`), the radio types up to seven, so it is worth asking again with [kernel-real-cards](#kernel-real-cards-kernels-for-the-cards-of-a-real-process-taken).
- **Taken otherwise, 2026-12-24.** Once a transistor's inner nodes are solved for inside it ([inner-closed](06c-linear-solver-reuse-solve-sweeps.md#inner-closed-a-transistors-inner-nodes-taken-out-of-the-matrix-inside-it-taken)) its terminals show three directions and four rows, and the rule reads those as it was judged. What the inner nodes do beside following, one number a step, counts as a move (DECISIONS DN3).
- **The other way was built first.** Six directions and seven rows: 1,398 iterations for 1,398, but 384 bytes learnt a transistor for 96 and 397 ns beside an evaluation for 204. Dropped.
- **Measured.** The error of evaluating every transistor to six digits on two decks with SkyWater's cards; 17% and 41% of the transistors evaluated.

### cmg-width BSIM-CMG at eight lanes: TAKEN

- **What it is.** The width a kernel runs at comes from its row in the machine file; BSIM-CMG has none and gets the build's default, four. BSIM4's row says eight, on the same 256-bit vectors: two halves of a pack wait for each other's long operations less.
- **Measured.** 0.895 and 0.878 of a run, the same bytes; the kernel alone 1,334 cycles a transistor for 1,542. BSIM4's own gains 0.93.
- **Built** (29 December 2026): five rows of the machine file. Without replay 0.881 of the time on the paper's chains, 0.88 to 0.90 on logic, a ring and a sampler of 1,000 and logic of 100, alone; small circuits cost the same at either width. Cold, nominal and long cards 0.89 to 0.91, in a disturbed run.
- **Beside it, measured and left at four:** SkyWater's 0.979, 0.985, 0.990 and 1.003 in five pairs, too little for a row beside copies up to 2.8% off; the bipolars 0.962 on a chain of 1,002 and 1.051 on a mixer of six, and the smaller is the usual one; SOI 0.988, MOS1 1.008, MOS3 1.030. `logs/cmg-width-kinds.txt`.
- **Independent in it.** The transistors of a pack: lanes.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `logs/cmg-width.txt`.

### cmg-units FinFET kernels with the card's zeros and ones folded: TAKEN

- **What it is.** VerA folds a card's zeros and ones where a shape asks for it. BSIM4's shapes do, ASAP7's do not.
- **Measured.** The n kernel goes from 3,310 statements to 2,645, 44 exponentials to 27, 31 logarithms to 24; the kernels alone take 0.78 and 0.86 of the cycles at eight lanes. Charges within 5e-15 of today's, currents within 1.05e-11, where 1e-12 was asked and the project's own limit for a kernel is 1e-9.
- **Price.** A card whose zeros differ is refused by the folded shape, so today's five stay behind the new five: some 146 s of one processor and at most 1.7 MB of code each (VK16's price for today's), in builds that have the model.
- **The bound on top of the two before it** (29 December 2026, the lead's question): with replay and eight lanes the kernels are still 68% of the cycles on the paper's chains and a ring, 66 on a sampler, 48 on logic of 1,000 (samples, a disturbed run), so 0.78 to 0.86 of them is 7 to 15% of a run. Measured, alone: 12 to 18%.
- **Built** (29 December 2026, DECISIONS VK19): 0.82 to 0.88 of a run with replay, alone. A second card in each shape keeps from folding a factor that only mostly rounds to 1 and the numbers of mismatch; without it a sixth of the temperatures and every circuit of unlike transistors fell to the shapes behind. All eight cards of the kit are taken, from -40 to 125 degrees.
- **Closed with it:** one exponential in place of three (`x^2/3`, `x^-1/3`, `x^-4/3` differ by whole powers of x). True, and pointless here: folding takes the branch away.
- **Independent in it.** The transistors: lanes.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `fold/`, `logs/kernels-alone.txt`.

### kernel-phases A kernel cut to fit the instruction cache: DISCARDED

- **What it is.** At eight lanes on AVX2 the bench card's kernel is 52 KB of code, more than the first instruction cache, and its instructions come from the decoder. Cut into pieces that fit, each run over a pack, they come from the store of decoded ones.
- **Why closed.** 60 cuts, all the same bits; of the five best, timed alone, the best takes 1.06 of today's cycles. The front end is relieved as planned, 20 to 87% from that store, and the instructions a cycle stay at 1.2 to 1.8. Values that live across a cut cost 4 to 29% more instructions.
- **Lesson.** A counter that says where instructions come from does not say what they wait for. The first record's "it fits, 23 KB" was of other vectors, and it did not matter.
- **What would improve or reopen it.** What holds the kernel at three times the floor of its multipliers is not known: not the longest chain (100 cycles a transistor), not the divider (141), not the code's size.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `phases/`.
