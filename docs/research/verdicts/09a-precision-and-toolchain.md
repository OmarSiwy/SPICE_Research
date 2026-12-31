# Verdicts: precision, exact arithmetic and the toolchain

Topic: [09-toolchain-and-precision](../09-toolchain-and-precision.md). Most narrow-precision discards were priced on ESpice's BSIM4 lane kernel, about 26,500 instructions an evaluation, where a longer instruction chain cancelled any gain. The straight-line kernel has about 1,600 operations. That removes the chain argument; the accuracy arguments stand.

### ES-H1 The bit census: TAKEN (run; it decides four ideas)

**2026-12-22, campaign, both paths.** Run at last, on 21 cases and 10,000 transistors, with ce-publish. **Slopes:** at 24 bits and at 18, on every iteration, nothing changes: at most 2 rounds of 235, added error under 0.01 of its limit. What lost ESpice its decks was the published point, and ce-publish publishes another one. **Currents and charges:** at 24 bits, only in iterates that are not the last, rounds rise by 5% on `logic_1k`, 4 and 8% on `sampler_1k` and `ring_1k`, 9 to 11% on `logic_10k` and `sram_1k`, 41% on `tran_chain_10k` at a window of 32: a charge is differenced over a step of picoseconds, and 24 bits of it are more than a tolerance. At 18 bits it is worse. The setting of 45 to 47 bits for values was not run. A real f32 kernel makes errors of its own, taken here as 6 lost bits. [counts](../../../research/campaign/paths/logs/bits-1.txt).

**What it is.** A host build that rounds every value or derivative to k bits (Veltkamp's split, three operations) and runs the whole test corpus. Three settings: values to 45 to 47 bits, derivatives through f32 on every iteration, and derivatives through f32 on the confirming iteration only.

**Reasoning.** Named as the first step before any narrow kernel, in the longest precision study we have, and never run. It needs no card and prices ES-DS, ES-G4 and ES-H2 at once.

**Next.** Run it on R5-K1's kernels over the 25 circuits of the ngspice comparison: one day. It decides three rows.

**Evidence.** [espice 14: H1 The bit census](../sources/espice/14-precision.md#h1-the-bit-census), [espice 14: Not determined](../sources/espice/14-precision.md#not-determined)

### ES-H2 f32 lanes on the confirming iteration only: DISCARDED (ES-G4 needs no such guard)

**2026-12-22, campaign, both paths.** On the CPU: closed, counted and priced: f32 slopes are safe on every iteration (ES-H1), so nothing has to be repeated; what they save is half of 17 of the 78 ns of an evaluation, 11%, and that belongs to ES-G4. On a card: closed, counted: as on the CPU, no iteration needs the test this idea adds. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Use f32 derivatives only on the iteration that is expected to say "converged". If it does, the published point is the one an f64 step produced. If it does not, repeat that iteration in f64.

**Reasoning.** SPICE publishes the point it linearised at, and discards the confirming update. So its Jacobian decides a yes or no and nothing else. In a toy here, 2,000 steps published identical bits with half the wide linearisations; f32 on every iteration moved every point, by up to 9e-9 V.

**What it assumed.** Priced for a 4060: 1.09 to 1.45x on the kernel. With R5-K1 about half the work is derivatives (779 of 1,592 operations are values), so an FP64-poor card gains at most about 1.3x on a two-iteration step (argued here). On the host f32 lanes gain about 2x on that half.

The better form today may be on the host: a confirming pass that evaluates values only. R5 measured 61 of 78 ns, 22% of one pass, and PLAN leaves it to the owner.

**Lesson.** It has the shape of the rule the owner rejected (ES-C2), but carries no accuracy number and never publishes a narrow step.

**Next.** ES-H1 setting 3, count flipped verdicts. Kill line: one flip that moves a published value beyond tolerance. The owner decides.

**Evidence.** [espice 14: H2 f32 lanes on the confirming iteration only](../sources/espice/14-precision.md#h2-f32-lanes-on-the-confirming-iteration-only), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); [precision_f32_confirm.py](../examples/precision_f32_confirm.py)

### ES-G4 f32 derivative lanes on FP64-poor cards: OPEN: safe with ce-publish; small on a datacenter card

**2026-12-22, campaign, both paths.** The reason for closing it is gone. It lost circuits because the point that was published was the one linearised at, and an error there is divided by the step in the next solve. With ce-publish the slopes only steer: at 24 and even 18 bits no count moves and the added error stays under 0.01 of its limit on 21 cases, gain and attack included (ES-H1). What is left is what it is worth: values alone take 61 of an evaluation's 78 ns, so half of the rest is 11% of an evaluation on a CPU, and 2% of the loop on an H100. On a card with f64 at 1/49 of f32 it is worth at most about 1.3x (ES-H2's page); that is run E. As storage for the window's solve f32 slopes are taken (ES-f32jac).

**What it is.** f32 derivatives on every iteration, f64 residual.

**Reasoning.** The root is unchanged but the published iterate is not the root. An error of a millionth of the tolerance at the operating point became 60 times the current tolerance at the first time step, because the next solve multiplies it by C/dt. Two earlier builds lost 2 and 4 circuits, by up to 10%.

**What it assumed.** The gain was 1.48x on a 4060 sweep at 63% derivative work; it is less with the straight-line kernel's 51%. The accuracy failure is independent of cost.

**Lesson.** "It only steers convergence" is false when points are differenced over small steps.

**Next.** ES-H1 setting 2 on today's circuits; only for FP64-poor cards.

**Evidence.** [espice 14: What this repository already measured](../sources/espice/14-precision.md#what-this-repository-already-measured), [espice 14: 6. Verdict and ranking](../sources/espice/14-precision.md#6-verdict-and-ranking)

### ES-H3 A condition census in the solver: TAKEN (run once, outside the core)

**2026-12-22, campaign, both paths.** Run on the step matrices of nine cases with `../../../research/campaign/paths/explicit.py`, 8 to 10 matrices each, 1-norm by Hager's estimate, unscaled: `tran_chain_100` 4, `ring_100` 5, `sram_100` 12, `sampler_100` 17, `logic_1k` 32, `logic_10k` 42, `logic_100_rc` 100, `tran_post_200` 190, `mesh_100` 45,000. f32 resolves 1.7e7, so a factor or an inverse in f32 keeps at least two digits on the worst of them, which is why f32 changes no count (ES-LUF32, ES-f32jac). The capacitance over the step keeps these numbers small; an operating point has none and was not measured, nor was an extracted layout.

**What it is.** Estimate each fresh factor's condition number (Hager's method: four or five solves) and print the worst a circuit.

**Reasoning.** No condition number of any of our circuits is known, though N2's f32 factor, ES-LUF32 and every "f32 is enough" rests on one. Published circuit matrices span 5e3 to 4e22.

**Next.** One debug statistic on the bench. The operator contract already has a slot for the estimate; request 8 asks for it before planning.

**Evidence.** [espice 14: H3 A condition census in the solver](../sources/espice/14-precision.md#h3-a-condition-census-in-the-solver), [espice 14: Circuit Jacobians](../sources/espice/14-precision.md#circuit-jacobians), [requests](../../REQUESTS.md)

### ES-DS Pairs of f32 for f64 values: OPEN: re-judge (FP64-poor cards only)

**2026-12-30, bounded again, no code.** On an RTX 3070 the transistors in f64 are 17.5 of the 47.7 s of `layout_rw`, at 17 ns each (measured, 25 December); FinFETs should take some 40 (estimated from their operations). At 2.6 to 10 times on that work a run would lose at most 11 to 16 s, a third; an H100 nothing. Before a kernel: ES-H1 at 45 and 47 bits on today's nine kinds and on FinFETs, by pairs against a careful run; and what takes the oracle's place, for the card's bits would no longer be the host's. After the rest of `card-more`, if at all (the lead).

**Settled 2026-12-22 (check): `closed: argued`.** Lanes disagreed (solve: closed: measured). Closed by counting operations and bits, never by running a kernel.

**What it is.** Carry each f64 value as a pair of f32: the value and what rounding lost. With a fused multiply-add a product takes 9 operations, a sum 20, a divide 18 to 31.

**Reasoning.** It carries 45 to 47 bits, not 53, at f32's exponent range, so no result equals the host's. Closed because on a 4060 the pair form lengthened a chain that already bound the kernel: 1.06 to 1.14x over ES-G4.

**What it assumed.** **The chain argument is gone.** It was a property of a 26,500-instruction kernel. With 1,600 operations and a thread an instance, an FP64-poor card is bound by its FP64 pipe again. The study's own cost of 5.8 to 10.4 narrow operations a flop against a budget of 27 to 60 gives 2.6 to 10x on the value work.

The accuracy argument stands: a high-impedance node held by gmin alone errs by 4 to 35 uV, and charge differences at 1 ps by several `abstol`.

**Next.** ES-H1 at k = 45 and 47 says which circuits it loses. Only then a kernel. Never on the host or a datacenter card, where the budget is 2.

**Evidence.** [espice 14: 3. Where it would pay](../sources/espice/14-precision.md#3-where-it-would-pay), [espice 14: The lane kernel on the 4060](../sources/espice/14-precision.md#the-lane-kernel-on-the-4060), [espice 14: 6. Verdict and ranking](../sources/espice/14-precision.md#6-verdict-and-ranking); [precision_double_word.py](../examples/precision_double_word.py)

### ES-TS Triples of f32, or exact f64 from f32 words: DISCARDED

**What it is.** Three f32 words a value, or rebuilding f64's exact bits from f32 words.

**Reasoning.** More accurate than f64 but not equal to it: about one operation in 8,192 rounds the other way. 38 to 42 operations each, which loses at the rate real kernels reach.

**What it assumed.** Holds.

**Evidence.** [espice 14: The plain answers](../sources/espice/14-precision.md#the-plain-answers), [espice 14: The budget per f64 operation](../sources/espice/14-precision.md#the-budget-per-f64-operation)

### ES-F16 Pairs of f16 for f32: DISCARDED

**What it is.** A pair of f16 in place of f32: the owner's original question.

**Reasoning.** 22 bits against 24, 6 to 31 operations for one, and a range that cannot hold `gmin`, `abstol` or a femtofarad.

**What it assumed.** Holds on any machine.

**Evidence.** [espice 14: The plain answers](../sources/espice/14-precision.md#the-plain-answers)

### ES-I64 f64 in the integer pipe: DISCARDED

**What it is.** Exact f64 arithmetic in the integer pipe, about 30 instructions an operation by hand count.

**Reasoning.** Bits would be right. It needed under 14 instructions to match ES-G4 on a 4060, and its chain grew 5.6x.

**What it assumed.** The chain argument weakened as in ES-DS, but the ceiling is the pipe ratio over the count: 49 / 30 is 1.6x on an L4, 61 / 30 is 2x on a 4060, before register pressure.

**Next.** Would need a proven operation under 15 instructions.

**Evidence.** [espice 14: The lane kernel on the 4060](../sources/espice/14-precision.md#the-lane-kernel-on-the-4060)

### ES-CR Correctly rounded exp and log with an f32-word card body: DISCARDED (replaced)

**2026-12-22, campaign, both paths.** On the CPU: closed, measured: the kernel's own table-free functions already give one set of bits. On a card: closed, measured: the card runs the same functions, and 0 of 76,000 values differ in any bit from the host's, so nothing needs a correctly rounded pair.

**What it is.** Correctly rounded `exp` and `log` so that host and card agree through different code, the card's using f32 words.

**Reasoning.** 1.3x at best on an FP64-poor card by hand count, and it needs a proof for each function.

**What it assumed.** R5-K5's functions use only IEEE operations, so both sides already run one body with the same bits.

**Evidence.** [espice 14: 6. Verdict and ranking](../sources/espice/14-precision.md#6-verdict-and-ranking), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### ES-LUF32 f32 factor with an f64 residual, whole Jacobian: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, measured: 2 to 32% slower as a factor with refinement (lin-f32-host); as a preconditioner in f32 it is D-K18. On a card: won there as a preconditioner: the blocks' inverses in f32 under an f64 residual of Newton leave every count as it was (counted, cp-apply narrow=7), 21.5 to 20.0 ms for the loop with the other parts in f32 (priced, H100). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Factor the whole Jacobian in f32 and refine with f64 residuals.

**Reasoning.** Built in ESpice and slower on every circuit, 2 to 32%; 35% of solves fell back on one. A small conductance beside a large one vanishes in f32 and makes the matrix singular, and the fallback needs an accuracy number.

**What it assumed.** Its ceiling was 1.27x of a run dominated by a slow factor. Tiles have since removed most of that cost.

**Next.** Alive only as a preconditioner of a well-scaled mesh block (N2, owned by `linear`).

**Evidence.** [espice 14: The ceiling, and what was measured](../sources/espice/14-precision.md#the-ceiling-and-what-was-measured), [espice 14: What breaks](../sources/espice/14-precision.md#what-breaks)

### ES-LTE32 Step control in f32: DISCARDED

**Campaign, 2026-12-22 (batch `card`): on a processor under 1%.** By the testbed's prices the bound costs 3 ns a device and step, an evaluation 80.5 ns and a step takes 2.8 of them (`logic_1k`): 1.3% of the evaluations alone, of which f32 saves half.

**What it is.** Compute the step bound in f32.

**Reasoning.** At most 1.07x, and it changes every printed time.

**What it assumed.** Holds. The bound is now computed on each device's charges and in vectors.

**Evidence.** [espice 14: On a full-rate FP64 card, and on the CPU](../sources/espice/14-precision.md#on-a-full-rate-fp64-card-and-on-the-cpu)

### ES-ARMS Speculation policy of costly arms as a build fact: OPEN

**2026-12-22, campaign, both paths.** On the CPU: built by construction: lanes compute both arms. On a card: settled on data-centre cards: both arms, measured at 0.555 ns a transistor; open only on a card poor in f64, run E: up to 28% of the kernel's f64 work (model).

**Renamed 2026-12-22**: this was `ES-SPEC`, which differed only by case from another idea, `ES-spec` (speculative retries).

**What it is.** For expensive arms of a model, choose per target between computing both arms and selecting (good for lanes) and branching (good where FP64 is scarce).

**Reasoning.** Up to 28% of the kernel's FP64 work after ES-G4, sign unknown because of registers and divergence.

**What it assumed.** R5-K1 computes everything. On a datacenter card that is right.

**Next.** Measure only if an FP64-poor card becomes a target.

**Evidence.** [espice 10: 5. Mapping onto `kernels/lu.zig` and `lu_tables.](../sources/espice/10-device-lu-chain.md#5-mapping-onto-kernelsluzig-and-lu_tableszig), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### A3 Delta-anchored f32 evaluation: pointer to r1-A3

**Settled 2026-12-22.** One idea, one verdict: [r1-A3](10b-device-evaluation-math.md#r1-a3-delta-anchored-evaluation-in-f32-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; accuracy on a 4-unknown toy only; best number 7.5e-12 A error against 5.6e-10 plain f32 (toy).

**What it is.** Keep an f64 anchor (last accepted point) per device and evaluate only the change since then, in f32, with rules a compiler can apply: `d(ab) = a db + b da + da db`, `d(exp a) = exp(a) expm1(da)`.

**Reasoning.** Errors are 6e-8 of the change, not of the value: 2.5e-17 A at a nanovolt, 7.5e-12 A at ten millivolts. It never subtracts two charges.

**What it assumed.** Costs 3 to 5 operations each, so it is dead where f32 is only twice as fast. All evidence is a two-junction toy whose transistor never changed region.

Replay (PLAN 1C) is the first-order version of the same idea at f64, already chosen and measured. A3 adds the exact nonlinear change for the devices replay must re-evaluate.

**Next.** FP64-poor cards only. Replay recorded BSIM4 trajectories, compare with f64 in units of `abstol`. Kill line: over 5x the f32 operations, or any circuit over its current tolerance.

**Evidence.** [round 1: A3. Delta-anchored device contract (delta-MNA)](../sources/lead/RESEARCH-challengers.md#a3-delta-anchored-device-contract-delta-mna), [round 2: A3. Delta-anchored device contract: **stands on](../sources/lead/RESEARCH-challengers-v2.md#a3-delta-anchored-device-contract-stands-on-h1-only-as-a-tolerance-class-kernel-dead-on-h0-and-h2-one-part-is-promoted-b8); [precision_double_word.py](../examples/precision_double_word.py)

### B8 Charge change since commit in f64: pointer to r2-B8

**Settled 2026-12-22.** One idea, one verdict: [r2-B8](02b-assembly-and-reductions.md#r2-b8-charge-change-since-the-last-accepted-point-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; toy; best number error current u*dq/h instead of u*q/h (toy).

**What it is.** The device returns the change of its charge since the last accepted point, computed in f64, and the integrator never subtracts two charges.

**Reasoning.** Subtracting leaves an error current of about 1e-16 x charge / step: 6.6e-14 A for 0.3 uC at 1 ns here, against 7e-17 A or less for the change. ESpice computes a tenth of `abstol` for 1 nC at 1 ps.

**What it assumed.** Accuracy, not speed. Real charges in our cases are femtocoulombs, where the error is seven orders below `abstol`.

**Next.** Kill test: nanocoulombs at a picosecond step (power devices, package capacitors). Dead if the printed waveform does not move.

**Evidence.** [round 2: B8. Cancellation-free charge contract (new; all](../sources/lead/RESEARCH-challengers-v2.md#b8-cancellation-free-charge-contract-new-all-classes-accuracy-not-speed), [espice 14: Where it stops](../sources/espice/14-precision.md#where-it-stops); [precision_double_word.py](../examples/precision_double_word.py)

### B4-f32 f32 as an estimator level: DISCARDED with r2-B4 (it works; what it speeds does not)

**2026-12-22, campaign, both paths.** Run on the amplifier's offset with real BSIM4, 10 and 120 parameters, 1.5 to 7.5 mV. The bias it needs to remove is tiny: one or two samples in f64 pay for it. It takes 1.2 to 1.6x off the work of the levels. The levels themselves beat plain control variates (r1-A5) only at 120 parameters: 1.9 to 3.2x with f32 at 1.5 to 3 mV, 0.12x at 7.5 mV, and never at 10 parameters. That window is where both reopen together. [counts](../../../research/campaign/last/logs/single.txt).

**What it is.** In multilevel Monte Carlo, run the first level (87% of lanes) in f32 and let a small f64 level remove its bias.

**Reasoning.** Unbiased by construction: each level's quantity appears twice with opposite signs. No accuracy number is needed. The published support puts loose arithmetic on coarse discretisations; levels indexed by solver iteration are our own.

**What it assumed.** On the host f32 doubles the lanes and R5 measured 38 ns against 76. The study priced it only for FP64-poor cards, but it applies to the CPU too.

**Lesson.** Filed under "GPU" and forgotten for the CPU.

**Next.** Set level 1 to f32 in B4's toy: is the bias inside the error bar, and is the level-2 variance unchanged? An afternoon.

**Evidence.** [round 2: B4. Iteration-level multilevel Monte Carlo on a](../sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### R5-F32 f32 for early Newton iterates: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, counted: currents and charges of 24 bits in the iterates that are not the last cost 4 to 21% more rounds of a window of 8 on four circuits of 1,000 transistors and 31% on tran_chain_10k; the line was 5%. On a card: closed, counted: at a window of 32 rounds rise 9% on logic_10k and 41% on tran_chain_10k, and each costs as much as 6 applications: 21.5 to 24.7 ms before any saving in the evaluation, which is 3.4 ms in all.

**What it is.** f32 for the early Newton iterates of a time step.

**Reasoning.** 38 against 76 ns at 16 lanes, at most a third of a bill that is already the smaller part, and a transient step has two iterates, one of which must be f64.

**What it assumed.** Judged under today's costs.

**Next.** Cold operating points take tens of iterates; that case was not separated.

**Evidence.** [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### B3 Exact-product fronts on tensor cores: OPEN

**2026-12-22, campaign, both paths.** The CPU is closed by price: 15 to 36 INT8 products for one of f64 at 8 times the lanes is 1.9 to 4.5 times slower. A100 and H100 are closed by measurement, 0.04 to 0.39 of native. Open only on a card poor in f64, where nobody has timed the narrow updates that real fronts make (run E); and since a layout's matrix is factored 3 to 13 times a run, that update is a small part of any run there too.

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (linear: closed: argued). Measured dead on A100 and H100 (0.04 to 0.39x) and alive on an L4 (4.9x at order 4,000). The core holds the slot, `front.exactProduct`, as a known gap. "Closed" was true of one class of card.

**What it is.** Do the dense update inside a wide front with exact integer products on tensor cores: split f64 matrices into residues modulo 16 numbers below 256, multiply each pair in INT8 exactly, rebuild and round once.

**Reasoning.** 15 to 20 INT8 products match one f64 product's accuracy, and the result does not depend on summation order, so host and card could agree bit for bit. Measured against native products: 0.04 to 0.39 on an A100, 0.07 to 0.35 on an H100, 1.4, 3.9 and 4.9x on an L4 at orders 1,000, 2,000 and 4,000.

**What it assumed.** Dead on datacenter cards by measurement. Real fronts are 615 to 3,521 wide, but their updates have rank 24 to 741, a shape nobody has timed under emulation.

**Lesson.** Published 16 to 30x came from square matrices of order 8,192 and more.

**Next.** Emulated rank-k updates, k = 32 to 512, on an L4 or Blackwell card. Kill line: under 2x native. Only for circuits with fronts over 1,000, which are outside the 25 bench cases.

**Evidence.** [round 2: B3. Exact-product dense fronts on tensor cores (](../sources/lead/RESEARCH-challengers-v2.md#b3-exact-product-dense-fronts-on-tensor-cores-new-the-owners-narrow-format-lead-applied), [r4 gpu: T9. Dense matrix product, GFLOP/s (2n^3 over med](../sources/r4/gpu/REPORT.md#t9-dense-matrix-product-gflops-2n3-over-median-time-of-5), [brief: 2.5 The state of the research](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research); [precision_exact_product.py](../examples/precision_exact_product.py)

### R2-FP8 FP8 or FP4 tensor carriers: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: no processor we target multiplies FP8 or FP4.

**What it is.** FP8 or FP4 numbers as carriers for exact products.

**Reasoning.** FP8 needs 121 to 196 products where INT8 needs 36; FP4 cannot hold a slice.

**What it assumed.** Holds while tensor cores run INT8 as fast as FP8.

**Evidence.** [round 2: C.1 Techniques](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques)

### R2-CPLX Complex products by residues: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, priced: 15 to 36 INT8 products for one of f64, and a processor's vector has 8 times the INT8 multiply-adds: 1.9 to 4.5 times slower at best. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Exact products for complex matrices.

**Reasoning.** 22 to 30x at large order on a consumer card, but our complex blocks are far below the size where it pays.

**Next.** A dense harmonic-balance Jacobian past order 1,000.

**Evidence.** [round 2: C.1 Techniques](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques), [round 2: C.2 Fit to each simulator kernel](../sources/lead/RESEARCH-challengers-v2.md#c2-fit-to-each-simulator-kernel)

### R2-CBG Compressed Krylov basis (FRSZ2): DISCARDED

**2026-12-22, campaign, both paths.** The assumption was N2, a few percent of the work in the basis. In a card's window the basis is half of the bytes of an application, so it matters there. Plain f32 is enough: no count changes on four circuits and the accuracy class passes on 21 cases. By itself it is 2% of the loop on an H100; one pass of Gram-Schmidt instead of two, which changes no count either, takes 10%; with a kept polynomial (r3-product) most rounds have no basis at all.

**What it is.** Store a Krylov basis compressed, compute in f64.

**Reasoning.** Up to 1.5x on a V100 where the basis dominates. N2 keeps 17 to 81 vectors, a few percent of its work.

**What it assumed.** Argued from vector counts, never timed. The share grows on memory arrays (49 to 81 iterations).

**Next.** Only if orthogonalisation passes a fifth of N2's time.

**Evidence.** [round 2: C.1 Techniques](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques)

### R2-ABJ Adaptive-precision block Jacobi: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed: what it adapts is storage, and all blocks can be f32 (D-K18). On a card: closed, counted: every block in f32 changes no count on four circuits, so there is nothing to choose block by block.

**What it is.** Block-Jacobi preconditioner with each block stored in the least precision that serves.

**Reasoning.** Storage only; and Jacobi-type preconditioners diverge or need 10 to 98 iterations on our matrices.

**Evidence.** [round 2: C.1 Techniques](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques), [r3 audit: 5.4 Dead (measured, and reproduced here unless m](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### R2-DSCHUR Dense Schur complement of a rail mesh: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, counted: 2.2e10 multiply-adds against 1.2e7 for the sparse factor, 1,800 times the work. On a card: closed, priced: 0.38 ms a factor on an H100 at the rate of a dense product, 28 of them a round 11 ms, against 0.51 for the round's whole solve; it fits only as a matrix held for the run, which is another idea (cF08). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Form the dense Schur complement of a supply mesh and factor it on a card.

**Reasoning.** 2.2e10 multiply-adds against 1.2e7 for the sparse factor.

**What it assumed.** Holds on any machine.

**Evidence.** [round 2: C.2 Fit to each simulator kernel](../sources/lead/RESEARCH-challengers-v2.md#c2-fit-to-each-simulator-kernel)

### R5-K1 Straight-line kernel per card shape: TAKEN

**Campaign, 2026-12-22 (batch `card`): taken on a card too.** The same generated kernel (VerA 591672b0), compiled to PTX through Zig, evaluates BSIM4 in 0.555 ns a transistor at 163,840 on an H100 and 0.912 on an A100, launch and wait included; 26.8 and 32.8 us at 16,384. Kill line 4 ns. ESpice's kernel: about 15 and 21 ns there. 255 registers and about 500 bytes spilled a thread, which did not matter. Within 1.7e-13 of VerA's own evaluation at 400 points on four cards. Without limiting, gather and reduce; one container a card. [run 1](../../../research/campaign/card/kernel/run1.txt)

**What it is.** Compile a model to one branch-free kernel per card shape, 24 outputs, no charges at DC. Owned by `device`; here only what it means for cards.

**Reasoning.** 76 ns here and 80.5 on Zen 4 against 900 to 1,111. It is also the right card kernel: no divergence and no lead protocol, tables or library calls.

**What it assumed.** Never compiled for a card. Risks: registers (values live across 1,592 operations; ESpice's kernel used 255 and spilled) and the 288 constants of a card shape.

**Next.** PTX and `ptxas` register count of the n-channel kernel, no card needed.

**Evidence.** [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [PLAN: Step 1. The three that move everything](../sources/lead/PLAN.md#step-1-the-three-that-move-everything); [card_entry.zig](../examples/card_entry.zig)

### R5-K5 Table-free exp and log: TAKEN

**Campaign, 2026-12-22 (batch `card`): bit equality on a card is measured.** 0 of 76,000 outputs of the BSIM4 kernel, which calls both functions, differ in any bit between the host and an H100 or an A100. [run 1](../../../research/campaign/card/kernel/run1.txt)

**What it is.** Vector `exp` and `log` from IEEE operations only, without tables.

**Reasoning.** The same bits at widths 1, 2, 4 and 8; 1.01 and 0.78 units in the last place at worst. Gompute's `exp` reads a 2,048-entry table, two loads a call on a card.

**What it assumed.** The published version uses fused operations, which cards have, so equality should carry over. Unproven.

**Next.** Add both to the card oracle. The example's `exp` without fusion emits PTX with no table and no `fma`.

**Evidence.** [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r3 toolchain: 2b. CUDA without a GPU](../sources/r3/toolchain/REPORT.md#2b-cuda-without-a-gpu); [card_entry.zig](../examples/card_entry.zig)

### R3-GEN Bodies generic over the lane family: TAKEN

**What it is.** Write every kernel body once, generic over its lane type. Width 1 is the scalar oracle, wider ones are SIMD, and the card runs width 1.

**Reasoning.** Zig 0.17.1 does not vectorise a plain loop, even with `noalias`. The generic body gave 1.70 to 1.96x at width 4 and equal bytes over 4.2 million elements.

**What it assumed.** Holds. The bit oracle alone justifies it.

**Evidence.** [r3 toolchain: 2a. Auto-vectorization, by disassembly (ReleaseF](../sources/r3/toolchain/REPORT.md#2a-auto-vectorization-by-disassembly-releasefast-native-cpu); code `core/lanes.zig`; [card_entry.zig](../examples/card_entry.zig)

### R3-ARG Launch arguments derived from the kernel's signature: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](08c-gpu-placement.md#core-cut-the-first-card-path-out-of-the-core-taken)).

**What it is.** Derive a launch's argument list from the kernel's signature at compile time.

**Reasoning.** The driver takes untyped pointers, so a swapped column would be a silent wrong answer. Now it does not compile; two tests prove it.

**Evidence.** [r3 toolchain: 2d. Typed launch (`spike/src/exec.zig`, 61 lines](../sources/r3/toolchain/REPORT.md#2d-typed-launch-spikesrcexeczig-61-lines); code `exec/launch.zig`

### R3-W8 Width 8 as the default: DISCARDED (as a default)

**2026-12-22, campaign, both paths.** On the CPU: closed, measured: 8 lanes gain 1.24x over 4 on plain arithmetic and lose where a library function runs lane by lane; the straight-line kernel takes 86 ns at 8 and 100 at 4, so the width is a row per kernel and no default. On a card: cannot exist there: the width of a warp is fixed at 32; what a card can choose is the threads a block, and that is not this idea.

**What it is.** Eight f64 lanes everywhere on AVX-512.

**Reasoning.** 1.24x over four on plain arithmetic, 1.04x with `exp`, 0.81 to 0.91x where `log1p` runs one lane at a time.

**What it assumed.** **Those bodies had scalar library calls.** R5's table-free kernels take 86 ns at 8 and 100 at 4: 1.16x. So width 8 is right for the new kernels and for the lane factors.

**Lesson.** A property of three toy bodies was written up as a property of the CPU.

**Next.** Width stays a row per kernel in the machine file.

**Evidence.** [r4 audit: 1. Rerun](../sources/lead/round4-AUDIT.md#1-rerun), [r3 toolchain: 5. Indicative timing](../sources/r3/toolchain/REPORT.md#5-indicative-timing), [r5 evaluation: 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates)

### R3-T2 Lane-exact packed f64 log1p: pointer to r3-T2

**Settled 2026-12-22.** One idea, one verdict: [r3-T2](10b-device-evaluation-math.md#r3-t2-lane-exact-packed-log1p-expm1-tanh-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; call count measured; gain not; best number width 4 gained only 1.96x with 4 scalar calls an iteration (measured).

**What it is.** A vector `log1p` (also `expm1`, `tanh`) with the scalar's bits.

**Reasoning.** The library's runs one lane at a time; the body that uses it gained only 1.96x at width 4. The gain of a packed one was never measured.

**What it assumed.** BSIM4's straight-line kernel does not call it; the hand-written models may.

**Next.** Build only for a kernel that needs it. Kill line: under 1.2x.

**Evidence.** [r3 toolchain: 7. Candidates](../sources/r3/toolchain/REPORT.md#7-candidates)

### R3-Z18 Move to Zig 0.18: OPEN

**2026-12-22, campaign, both paths.** Upkeep, not testable until Zig 0.18 is released. All of Gompute sits in `src/base/exec`, so the move is one directory. Then: the codegen probe and the full tests on both.

**What it is.** Move to Zig 0.18 and the Gompute that needs it.

**Reasoning.** Its loop vectoriser would make plain loops fast, but not loops that call `exp`. Gompute dropped the layer 0.17 code uses. No 0.18 compiler could be obtained in round 3; round 4 fetched 0.18.0-dev.349 from a mirror.

**What it assumed.** All Gompute calls sit in `src/base/exec`, so the move is one directory.

**Next.** When 0.18 is released: the codegen probe and the full tests on both.

**Evidence.** [r3 toolchain: 6. Zig 0.18.0-dev](../sources/r3/toolchain/REPORT.md#6-zig-0180-dev), [r3 toolchain: 4. Back-port cost](../sources/r3/toolchain/REPORT.md#4-back-port-cost), [r4 gpu2: 1. The build](../sources/r4/gpu2/REPORT.md#1-the-build)

### R3-GTRAP Gompute behaviours that fail without an error: TAKEN

- **What it is.** Seven facts of the pinned Gompute that a builder of card code must know.
- **Reasoning.** Read from its source. (1) `sum`, `min` and `max` reassociate, on the host too: none may serve a kernel that must keep its bits. (2) `AutoKernel` falls back to the CPU **silently** unless opened with `initStrict()`. (3) `.auto` probes the machine that **builds**; with no card there the CUDA kernel does not exist, so pin the target. (4) `globalIdX(N)` must equal the launch's block size: right on CUDA, silently wrong on HIP. (5) A fault on the card appears at the next `synchronize`. (6) At this commit f32 math on a card computes in f64, so it runs at the f64 rate. (7) `@atomicRmw` on a card is always relaxed.
- **Assumed; does it still hold?** For the pinned commit abd75e4. The core obeys (1), by its own reduce, and (3), by pinned targets.
- **Lesson.** Handed from the reader of the audit to the toolchain topic, whose writer did not have that file.
- **Improve or reopen.** Recheck each when the pin moves. (2) and (4) deserve a test the day a session launches (CORE-45).
- **Evidence.** [r3 sources 2.10](../sources/r3/sources/REPORT.md#210-gompute-abd75e4-against-main), [r3 sources 1.2](../sources/r3/sources/REPORT.md#12-section-23-gompute). Added 2026-12-22 by the check: no row, verdict or topic held it.

### tc-one-library One compiled model library for every build: TAKEN

- **What it is.** VerA's models are compiled once per model into `libvera_models.a`, and every build links it, a release too.
- **Reasoning.** A release used to compile every model again inside every program: 5 minutes instead of 100 s.
- **Measured.** What the inline form gained: 0.989 of the time on seven circuits (0.974 to 1.005), same bytes; a Debug build of VerA writes a library that takes 0.987, so nothing is lost. Cold build 590 to 87 s, `test` after a core edit 115 to 28 s, another filter 4.7 to 0.9 s.
- **What would improve or reopen it.** A loop that calls a kernel many times a pack, where inlining would pay more than 1%.
- **Evidence.** DECISIONS ML11.

### tc-widths Compile only the widths a host can use: TAKEN

- **What it is.** A body over the lane family was compiled at widths 1, 2, 4 and 8. A program now holds those its host uses; the tests hold all four, since width 1 is the oracle of the others.
- **Measured.** `vs-driver` 112 to 81 s of one core; runs 0.990 to 1.004, same bytes.
- **Evidence.** DECISIONS ML12.
