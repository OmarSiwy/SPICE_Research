# Research behind the skeleton

What the four research rounds and two audits found, in one place, for every
registered item and every hook: the evidence and its label, the numbers, the
kill experiment and whether it has run. Where a lane report and the build
brief or an audit disagree, the brief's section 2 and the audits are right,
and this file follows them.

| File | Holds |
|---|---|
| `out/RESEARCH-challengers.md` | Round 1: candidates A1 to A14; scripts in `out/experiments.zip` (`e1_noise_mc.py` to `e5_limiter.py`) |
| `out/RESEARCH-challengers-v2.md` | Round 2: B1 to B8, the precision survey; scripts in `out/experiments2.zip` (`x1_orderings.py` to `x5_step_machine.py`) |
| `r3/<lane>/REPORT.md`, `DELTA.md` | Round 3, nine lanes; candidates T, N, F, P, S, H, X, L |
| `r3/audit/AUDIT.md` | Round 3 audit: every script rerun, 26 citations re-opened, the reconciled state (section 5) |
| `r4/<lane>/REPORT.md`, `DELTA.md` | Round 4, nine lanes; candidates M, O, G, D, Y, K, U |
| `r4/audit/AUDIT.md` | Round 4 audit: reruns, the stand-in GPU logs, 25 citations, "Do not adopt" (it does not cover `gpu2`) |

Paths are under `/home/claude/work/` (`round3/...` in the brief is `r3/...`).
Labels: **measured** (counts on toys, a synthetic family or real extracted
structure; device values synthetic unless said), **measured on a card**
(round 4 stand-in kernels, or ESpice itself where said), **ESpice-measured**,
**ESpice-model** (its A100 predictions, held-out error up to 30% of a deck
wall), **published**, **argued**. No candidate has a wall time; every gain
below is a count unless it says otherwise.

## 1. The registered items

Build brief 2.5 registers nine items. Each has a file whose header holds its
contract, its requirement codes, its class, the features that admit it, its
fallback, its oracle and its kill experiment (`tests/registered.zig` checks
the declarations against `plan.Item`), and, where its body is a stub, a row
of the known-gap table (docs/TESTING.md).

| # | Item | Class | File | Body |
|---|---|---|---|---|
| 1 | Nested-dissection ordering for thick blocks | exact | `src/solver/linear/nested_dissection.zig` | known gap |
| 2 | B5 step machine | mode | `src/solver/integrate/step_machine.zig` | known gap; its parts (coefficients, dense output, events, defect ledger) are real |
| 3 | A6 adjoint sampled noise | analysis | `src/solver/integrate/adjoint_noise.zig` | known gap; the trajectory store (R8) is real |
| 4 | B4 multilevel Monte Carlo | estimator | `src/estimate/multilevel.zig`, `src/operating_point/root.zig` (`chord`) | real, tested against plain Monte Carlo; the shared factor built (request 19, DECISIONS RM8), pinned |
| 5 | N2 torn Krylov | tolerance | `src/solver/linear/torn_krylov.zig` | known gap |
| 6 | P1 and P2 bit-equal bypass | exact | `src/solver/nonlinear/bypass.zig`, `src/device/assembly/bypass.zig` | real, bitwise against every instance evaluated; pinned, not chosen (DECISIONS RM4) |
| 7 | P4 wave-order start | mode | `src/solver/nonlinear/wave_order.zig`, `src/operating_point/waves.zig` | real, under the unchanged acceptance test; chosen for dear devices (DECISIONS RM6) |
| 8 | S4 warped envelope | analysis | `src/solver/integrate/warped_envelope.zig` | known gap |
| 9 | H1 host-ceiling gate | exact | `src/plan/place.zig` | real (the planner's) |

### 1. Nested dissection

- **Evidence.** Measured on real extracted structure (sky130 SPEF and DEF,
  synthetic device values), reproduced by both audits. 0.38 to 0.55 of AMD's
  flops on six designs of 73k to 795k unknowns; 0.47, 0.38 and 0.38 on the
  three largest (round 4 `bigdesigns`); 0.49 to 0.68 on three real matrices
  in round 3. It loses on two of four designs under 6k unknowns (thin: F/n 94
  to 1,683), hence the thick-block admission. It does not always shorten the
  supernode chain (replicas: 50 against 40, 115 against 58; round 3 audit
  2(a)).
- **Kill experiment.** The orderings of `r4/bigdesigns/run_design.py <name>
  struct`; dead if its flops are not below minimum degree's on a thick block.
  **Run** in rounds 3 and 4 on nine designs: not met on any thick one.
  ESpice's level-structure dissection (116 times the fill) is closed; a
  multilevel partitioner reopens it, which this registration uses.

### 2. B5 step machine

- **Evidence.** Measured on a toy and ESpice-measured. From 10 to 10,000
  gates it took 2.0 to 3.7 times fewer steps with zero event rejections and
  0.93 to 1.62 times the Newton iterations (round 2, round 3 `timescales`;
  one synthetic generator, 49 to 152 pins). ESpice: TR-BDF2 took 165 accepted
  steps against the trapezoid's 583 on a 52-edge pulse, but at 3.8 mV error;
  ngspice's trapezoid and Gear both took 584 points and 1,168 iterations at
  1.94 mV (0.157 mV at 1e-6) on that deck (round 4 `oracle`). Matched
  accuracy is open. Events on the dense output: 51 of 51 crossings found,
  time error 5.1% of the step at reltol 1e-2 to 1.3% at 1e-4, no rejected
  step; the incumbent's reject and land cost 7.00 rejections per waking
  crossing before ESpice's patches, 1.00 after. The defect audit must carry
  its charge between slabs, or the error is 2.3 to 4.7 times worse
  (reproduced). Not for oscillator-driven loops: on one behavioural PLL
  TR-BDF2 needs 1.6 times the trapezoid's Newton iterations and plain
  transient miscounts cycle slips at reltol 1e-3 (round 4 `dynamics`, toy).
- **Kill experiment** (round 2): ESpice's `d2_plain` and `d2_twin` and the RC
  ladder; dead if the audit misses the ladder failure, or if located events
  differ from landed ones by more than the deck's tolerance. **Run in part**
  (round 3 `timescales`, reproduced): the audit catches the ladder failure,
  so the first condition is not met. Located against landed on ESpice's
  twins at matched accuracy: not run.
- **Prior art.** US 8,437,988 claims event detection followed by a joint
  solve for the state and the crossing time; B5 as registered has none, and
  a failed check rejects and clips (decision 6.12), section 5.

### 3. A6 adjoint sampled noise

- **Evidence.** Measured on a toy (round 1 `e1_noise_mc.py`, the shared
  example on its 0.2 V tone, 600 steps): adjoint 2.8666 uV, equal to a
  forward full-covariance recursion to 3.9e-16 relative; noise Monte Carlo
  2.994 uV at 200 lanes, 2.843 uV at 2,000, 2.862 uV at 20,000. For
  stationary integrated noise of a time-invariant circuit the incumbent wins
  (350 sequential solves for 0.8% against 91 batched frequency points for
  0.9%). The forward alternative carries m(m+1)/2 unknowns per step
  (published, Demir 1994; 2,145 unknowns, about 17 hours). Needs jump
  matrices at events (argued); round 3 `literature` L3 names the saltation
  terms an event record must carry (the event function's gradient, the
  pre- and post-event right-hand sides, the reset map's Jacobian).
- **Kill experiment** (round 1): a StrongARM latch with BSIM4 noise,
  input-referred sigma against a 1,000-lane transient-noise run and against
  PSS plus PNOISE; dead if it disagrees beyond the Monte Carlo error or if
  the stored trajectory does not fit in memory with checkpointing. **Not
  run.**

### 4. B4 multilevel Monte Carlo

- **Evidence.** Measured on a toy (six parameters, DC), reproduced: 580
  times fewer passes than plain Monte Carlo for the mean (581 in the round 3
  audit), 1.68 times above the floor of its own control variate, but only
  for independent samples with the linear control variate (1.765e-5 against
  1.049e-5). Scrambled Sobol cut level-1 variance 15 to 53 times at 64 to
  1,024 lanes (X4; 24.8 times embedded in 96 dimensions, 3 to 5.5 times on a
  2-sigma indicator). Round 4: 590 times at 400 mismatch parameters on one
  120-unknown cascade (DC, toy). Tails: importance sampling as a plug-in,
  1.2e3 to 6.8e7 times fewer runs below 1e-4 (published, against a
  theoretical count), 3.2 times near 1.3e-3, failure near 1e5 variables.
- **Kill experiment** (round 2): round 1's A4 and A5 decks; dead as a
  default if the level-2 variance is above a quarter of level 1's, or if more
  than 10% of lanes leave the shared factor. **Run here** with the core
  (round 1's decks are not in this repository; the bench's ensemble and a
  chain at its switching point stand in; docs/BENCH.md section 21): no
  lane of `ensemble_op`'s 1,024 or of the BSIM4 sweep's 64 left the shared
  factor; the fine level's variance is 0.21 of the coarse level's on the
  chain (`tests/shared_factor.zig`), B4 within its error of plain Monte
  Carlo; wall time 3.4 times less on the ensemble (factor pairs 282,670 to
  276), 19.7 times on the BSIM4 sweep. **Verdict: keep**, under a pin: the
  planner cannot tell an ensemble from a sweep (DECISIONS RM8).
- **Here.** `src/estimate/multilevel.zig`'s test: on a problem whose levels
  are Newton budgets (1, 2 and 6 iterations), B4 matches plain Monte Carlo
  on 40,000 independent points within four combined standard errors and
  differs from the coarse level's biased mean by more than twenty.

### 5. N2 torn Krylov

- **Evidence.** Measured (multiply-add counts on real structure, synthetic
  device values, reproduced): at least 2 times on 58 of 59 design-draws
  above 1k unknowns; 6.8 to 17.5 times on three logic designs, 2.9 to 12.8
  times on two memory arrays, 1.6 to 2.1 times with half the gates
  switching; 17 to 42 iterations, 49 to 81 under stress. Gains are counts,
  not speed-ups (round 4 audit, over-reach 7). Published wall-clock gains for
  preconditioned Krylov on post-layout Jacobians are 3 to 18 times against
  SPICE3-class baselines without factor replay. The factor of real
  post-layout designs costs 93 to 555 solves, which meets the reopen bar of
  ESpice's closed stale-LU GMRES. An `f32` mesh factor as a preconditioner
  cost no extra iteration on six data sets; on a real grid the scaled
  condition number predicts when it stops being free.
- **Kill experiment** (round 3 `netlists`): Jacobians dumped from ESpice on a
  flattened housekeeping deck at 20 points across a clock edge; dead if
  median g exceeds 30 or the gain over nested-dissection direct is under 2
  times in time. Decision 6.12 (default) restates it as a gain in time, not
  30 iterations. **Run on counts only**: N2 fails the 30-iteration line on
  the two largest designs and under stress; with the gain test it passes on
  58 of 59 design-draws. The time test on a flattened real deck with
  production models, the most valuable kill experiment of the brief (build
  order 8), is **not run**: no production-model Jacobian on an extracted
  design exists.

### 6. P1 and P2 bypass

- **Evidence.** Measured on a toy model. P1 admits the first Newton
  iterate, 33 to 43% of evaluations here and never eligible in ESpice's rule
  (1.6 times on an OTA to 19 times on a chain fewer evaluations). P2: 13
  times fewer evaluations on an SRAM, 2.1 times on an inverter chain (round
  3 stated 6 times; its audit measured 2.1, mismatch 2), nothing on analog,
  0.9% on random logic at exact bits. On BSIM4 a whole-`Instance` key fails
  in transient (65 to 86% of equal-voltage pairs differ after two commits);
  key on the model row, the unknowns read and the held values, and re-read
  the per-instance charges at 0.54 to 0.57 of a dual `evalQ` (round 4
  `models`). ngspice's tolerance-keyed BSIM4 bypass skips 15 to 32% of
  evaluations and buys 8 to 15% of pre-layout transient time at 0 to 15%
  more iterations (round 4 `oracle`). ESpice: bypass hit rate 3% on BSIM4, 85%
  on a CMOS chain.
- **Kill experiments** (round 3 `prelayout`): P1, ESpice's `logic_bsim4_1k`
  and `chain_psp103_1k`, dead if evaluated instances fall under 30% or a deck
  leaves tolerance; P2, unique keys per iterate on
  `scaling_parallel_inverters_2000` and `sram_bsim4_10k`, dead if exact-bit
  duplicates are under 30% once P1 is on, or if the hash and gather exceed
  10% of one evaluation. **Run here** with the core on the bench's
  pre-layout cases (ESpice's decks are not in this repository; the bench's
  BSIM4 chains stand in), docs/BENCH.md section 19, results bitwise:
  P1 at exact bits skips 0.06 to 4.7% of BSIM4 evaluations (dead by its
  line; 79.6% on the square-law chain, whose evaluation costs about 4 ns);
  P2 shares 24.6% of the rest on a 500-stage BSIM4 transient chain, 42% on
  a 5,000-stage operating point, 9% on 64-lane sweeps, and its selection
  and copies cost 4.8% of an evaluation at 1,000 instances a batch, 17 to
  21% at 5,000 instances or 64 lanes. Wall: 12% less on the transient
  chain, 19 to 24% less on the deep operating point, 8 to 11% more on the
  BSIM4 sweeps. **Verdict:** P1 at exact bits dead on BSIM4; P2 kept as
  registered and built, pinned only (the planner does not choose it:
  DECISIONS RM4), since its duplicate line passes only where its cost line
  fails.

### 7. P4 wave-order start

- **Evidence.** Measured on a toy model: 4 to 9 evaluations per instance on
  feed-forward logic and chains where the continuation ladder took 92 to
  1,531 or failed; on five of nine circuits plain Newton or a node clamp
  equals or beats it by one or two evaluations (round 3 audit, over-claim
  17); the incumbent's limiting was a simplified port. The incumbent's real
  cost (ngspice with BSIM4 chains): 31, 82, 291 to 390 and 454 to 552
  iterations at 50, 200, 1,000 and 10,000 stages, 1,511 at 200 stages with a
  mid-rail input (round 4 `oracle`).
- **Kill experiment** (round 3 `prelayout`): ESpice's operating-point decks;
  dead if evaluations fall less than 3 times or the largest component holds
  over half the unknowns after tearing the rails. **Run here** with the
  core on the bench's cold-start cases (docs/BENCH.md section 20): with
  BSIM4, 6.1 to 18.9 times fewer evaluations (900 against 6,100 on 50
  stages, 90,000 against 1,700,000 on 5,000, 9,000 against 146,000 on the
  post-layout case; 9 to 10 an instance against the ladder's 61 to 170), 2 Newton iterations after the pass against 61 to 170
  on the ladder, wall time 2.7 to 9.7 times less; the largest component of
  a chain, rails torn, one unknown. On the square-law model it loses where
  plain Newton needs 5 iterations (its evaluations cost about 5 ns).
  **Verdict: keep**; chosen by the planner where instances stage at least 64
  outputs on average (DECISIONS RM5, RM6).

### 8. S4 warped envelope

- **Evidence.** Measured on a two-state VCO toy and published (Narayan and
  Roychowdhury, TCAS-I 2003, opened): 127 Newton iterations where the
  unwarped envelope took 6,281. Against the trapezoid on the PLL: 7.8 and
  10.4 times fewer VCO evaluations (round 4 audit corrects the lane's 12.6
  to 16 times, measured against TR-BDF2); no matched-accuracy point exists.
- **Kill experiment** (round 3 `timescales`): a ring VCO with BSIM4; dead if
  more than 30 harmonics are needed for 1% in frequency. **Not run.** D5
  (phase events) is a hook, on one behavioural PLL; round 4's audit says do
  not adopt "S4 with D5" as a registration.

### 9. H1 host-ceiling gate

- **Evidence.** Measured against ESpice's recorded decks (round 3
  `hardware`, reproduced): it decided 9 of 20 recorded decks, all correctly,
  with no card number (the four host-bound lane families, `chain_p103_1k`,
  `chainb4_2000`, `pinv2000` and the two logic 10k decks with the LU on the
  host, ceilings 1.07 to 1.25).
- **Kill experiment**: fails if it sends any deck of `placement.tsv` to the
  wrong side. **Run** by `tests/placement/replay.zig` on ESpice's 13 decks:
  every deck lands on its measured side or inside the tie margin but
  `txl_wide_batch_1000`, which no machine-file row prices (decision P3, a
  named known miss of that test).

## 2. The hooks

Design room only; nothing below is built (brief 4.5). Each row: the hook,
its evidence and numbers, and its kill experiment with whether it ran.

| Hook | Evidence and numbers | Kill experiment; run? |
|---|---|---|
| F1, X1, L1: a factor with three solve forms (replay, level schedule over inverted supernode blocks, inverse products) | Measured on real matrices: 7 to 9 times fewer levels, 120 to 408 levels per triangle remaining. On a card (stand-in) inverted blocks cut a one-right-hand-side solve 2.2 to 8.8 times on four factors. L1 is published (12.4 times over cuSPARSE on a V100, for the partitioned inverse) and unmeasured on a circuit matrix | F1: on an A100, the solve of `logic_bsim4_10k` and `sram_bsim4_10k`, panel sweep against inverted-block levels, dead under 2 times; X1: dead if a level costs over 10 times a column step or backward error after one refinement exceeds 1e-12; L1: dead if m exceeds a quarter of the chain or inverse factors lose six digits. Not run |
| G1: width cap on amalgamated blocks | Counts, six designs: at most 64 columns leaves 25 to 126 levels at 20 to 46% more entries; at most 256, 15 to 36 at 34 to 69% | Dead if the 64-column form is not 3 times faster than the level-scheduled column form on a card for a factor of 5e7 entries. Not run |
| F2, X2: front refresh across Newton iterations (warm Newton-Schulz) | One root front with exact children; 4.2 to 4.8 times the factor's arithmetic at three iterations, 8 to 9 at six | Dead if a root-path front needs over k/2 steps (F2), or median steps exceed 4 (X2). Not run |
| F3, X3: chain-free preconditioners | Synthetic family only | X3 dead past 40 outer iterations on an extracted deck. Not run |
| F4: nodal-companion form in an inductive mesh block | Measured on a toy: 10 to 15 iterations at 10 times, 22 to 36 at 100 times (0.1 nH) | A real package model: dead if the inverse inductance is not sparse enough to keep nnz within 2 times of MNA. Not run |
| N3: one-way stage preconditioner | 28 to 62 times on two designs of ten; past 40 iterations or no convergence in 26 of 28 draws on memory arrays and designs above 500k; with a lognormal gm spread its largest block grows from 92 to 4,395 | As N2's, dead if median g exceeds 40 on logic designs. Not run on real models |
| G2: N3 with capacitance inside each block | One 795k design from no convergence to 43 iterations | A real model on a flattened design of 100k transistors: dead if the largest block exceeds 10% of unknowns or median iterations exceed 40. Not run |
| G3: growth-rate probe | Classified 66 of 70 cases | Dead if "try it, fall back after 40 iterations" costs less on G2's deck. Not run |
| Y5c: device-free symmetric factor `G_wires + (2/h) C` as a constant preconditioner | 16 GMRES iterations at 1 ps, 53 or none at 10 ps | None stated. Not run |
| Y1b: block low-rank at 1e-2 as a preconditioner | On two real factors measured ranks give 0.60 and 0.74 of dense flops at 1e-4, 0.90 and 0.96 at 1e-8 | None stated |
| L2: shift plus deflation for ill-conditioned mesh blocks | Toy; 2 / 3 / 2 iterations | None stated |
| Randomised Cholesky as a fallback for irregular blocks | Dead on regular meshes (30 to 80 outer iterations against 4) | Fallback only |
| B2: shared mesh factor across lanes (post-layout corners and mismatch) | 2.0 to 2.7 times less per-lane work on real designs (46 times is dead as an expectation) | Not run |
| B3: exact-product fronts on tensor cores (H1 only) | Emulated over native DGEMM: 0.04 to 0.39 on an A100, 0.07 to 0.35 on an H100, 1.4 to 4.9 on an L4 (cuBLAS 13.0, measured on a card); rank-k shapes with k of 24 to 741 unmeasured | Dead if under 2 times at the median flop-weighted front size. Dead on A100 and H100 |
| B7: order for depth on H2 | Measured on the synthetic family: depth 291 under nested dissection against 507 (minimum degree) and 1,009 (COLAMD) at 40 by 40; real supernodal heights are 4 to 12 times larger (round 3 audit 2(a)) | None stated |
| B6, X6: parallel-in-time on H2 | B6 re-priced to 0.8 to 12 times (argued), its 7 to 57 times dead; X6: 4 to 5 parallel complex solves against 6 to 16 sequential (solve counts) | B6: dead if a 64-lane batch costs above 4 times one lane; round 3's model meets or nearly meets that line, round 4's slow stand-in chain does not. X6: dead if 5 complex lanes cost over 3 sequential solves. Not run on ESpice |
| S1 multirate in D1's form (stamp-based leaky ledger) | 5.4 to 9.2 times fewer unknown-solves on three toys with an ideal rail; 0.5 to 2.5 times in device evaluations once a resistive rail is shared; misses its bound on a sample-and-hold (4.2 to 5.2 times) | ESpice's `two_timescale_1000` and `mixed_tff_ladder` with nonlinear devices; dead if the error exceeds 2 times single-rate or audit evaluations plus rebuilds exceed half the saved solves. Not run |
| D2: rail shadow block | One circuit, rail noise under tolerance | A sky130 block with its extracted grid; dead past 10% of rows promoted. Not run |
| D5: phase events on the warped envelope | One behavioural PLL | Not run |
| Y3b, Y3c: oscillator starts and a slow-axis predictor under S4 | Y3c 1.2 to 1.5 times fewer Newton iterations (toy) | Y3c dead if under 1.15 times. Not run |
| S2: digital lookahead | Engine runs per event from 3.0 to 5.3 to 1, with a synthetic 150 ps delay; needs `min_response_delay` from VerA (zero by default) | `d5_bus`, `d4_tff100` with 10 ps clock-to-output; dead if runs per event stay above 1.5. Not run |
| Time pipelining on idle cores | Published 1.3 to 2.3 times on tiny circuits, not re-opened | Not run |
| P3: residual-confirmed step | 0.81 to 0.93 of predictor-Newton's cost at the measured values-only ratio (toy); the shape of ESpice's rejected C2 | On ESpice's corpus at reltol 1e-6: dead if matched-error cost exceeds 0.9 of predictor-Newton. Decision 6.2 first. Not run |
| P5, X9: deflation for further operating points | Latch: 3 of 3 solutions in 6, 5, 9 iterations; 9 of 27 on three latches before stalling | Not run |
| A7 for junctions only | Extended to MOS it fails 7 of 9 circuits (dead) | Round 1: hard-OP decks, dead if iterations fall under 20%. Not run |
| X5, Y2c: surrogate control variates | 25 times lower floor, 45 to 1,448 times under B4, only below 96 to 284 uV at sigma 51.7 mV (six parameters, toy); about 30 parameters argued | Not run |
| X11: lane start-state predictor | Iterations 2.00 to 1.27 on one 4-unknown circuit | Not run |
| Y4: structural index check | Correct on the shared example, the CV loop and the LI cutset; 39 ms at 152,974 unknowns; toy, no controlled sources | A hook (decision 6.12); round 4's audit: do not adopt "register Y4" |
| K4: kernel census from `ptxas` | An f64 divide is 22 to 23 instructions and 8 FP64-pipe slots; explicitly rounded multiply and add stay unfused (at the assembler, no card) | Not a candidate |
| B8: charge change since commit | Round 2, `f32` form on a toy | A deck with nanocoulomb charges at picosecond steps: dead if the waveform does not move. Not run |
| A3: delta-anchored `f32` evaluation (H1) | Round 1 | `bsim4va` delta kernel on three corpus decks: dead past the Newton current tolerance or 5 times the `f32` operation count. Not run |
| T1, T2: one argument block per kernel; a lane-exact packed `log1p` | Toolchain; T1 never run on a card (decision F4 keeps explicit parameters) | Not run |

## 3. What the audits settled

### Mismatches that change a claim

- Round 3 `prelayout`: the chain's bit-equal duplicates are 0.8935, not 0.966,
  and P2 gives 2.1 times, not 6 times, on the chain.
- Round 3 `netlists`: RAM128 under stress reproduces at B1 24 / 32, 1.4
  times and N2 38 / 48, 1.6 times, not the stated figures.
- Round 4 `models`: PSP103's values-only over dual ratio is 0.67 to 0.72,
  (`eval` plus `q`) over `evalQ` 1.89 to 1.96, dual `evalQ` 1.31 to 1.37 us;
  the stated 0.54 to 0.65, 2.05 to 2.08, 1.45 to 1.48 us do not reproduce.
- Round 4 `hardware2`: "refuted: 12.4 times" was wrong; the paper has it,
  for the partitioned inverse.
- Round 4 `bigdesigns`: N2's iteration range omits 49 and 81 under stress;
  "a 1% spread gives 4,395" is in no log.

### Round 4: do not adopt

1. `models`: PSP103 "0.54-0.65", "2.05-2.08", "1.45-1.48 us" (not reproduced).
2. `bigdesigns`: "a 1% spread gives 4,395" (no log); "seven designs" (six);
   "N2 7-17x" as a speed-up (counts); "budget 2 x 45 Krylov vectors" (argued).
3. `oracle`: "the first iterate is 37-50%, not 33-43%"; "refuted: the LU
   dominates post-layout".
4. `crossfield2`: "register Y4" (toy evidence, no controlled sources).
5. `hardware2`: the three 64-core win-table cells and "split H0" (no server
   measured); "refuted: 12.4x" (it is in the paper).
6. `gpu`: "the brief's price is three times too low" and "refuted: 1.78-3.92
   ps" (another kernel; the constants are confirmed); "a level costs 16-57
   us", knees of "120-480 lanes" and U3's thresholds as card properties
   (they are the stand-in's); "refuted: 1.4x on Hopper" (not reproduced);
   "120x is an H1 figure" (not measured).
7. `dynamics`: "5-10x" for S1 and "12.6-16x fewer evaluations than the best
   transient" (use 5.4-9.2x and 7.8-10.4x, marked toy); S4 "with D5" as a
   registration.
8. `references`: "the quadratic is in dependent claims".

### Round 3: over-claims, in short

Counts on toys or one synthetic family entered as win-table winners: N3 on
logic designs (one design), P4 as a host winner (five of nine circuits show
no gain), P3 as a mode (four toys, a flop ratio not measured on the bench),
S1 at 8.3 to 69 times (linear toys, unknown-solves only), B5 plus S2 (needs a
nonzero response delay), X1, X4 and X5 at "medium-high" (one family, one
toy), B1 plus X1 on H1 and H2 (on a B1 that fails on real designs), and the
toolchain's "0.17.1 costs almost nothing" (7.5% of ESpice's lines compiled,
lazily). Its "Dead" list (section 5.4) is in brief 2.5 as "Dead, by
measurement".

### Dead, by measurement (brief 2.5, both audits)

A7 extended to MOS; one-iterate accept; linearly implicit single-solve
steps; three-dimensional device tables; sparse tableau, loop analysis and
MONA as the core formulation; flat tearing and port reduction; Jacobi, FSAI
and local-inverse replacements of one block's triangular solves; randomised
Cholesky and tree sparsifiers on regular meshes; equality saturation of
device expressions; multirate with LTE-only acceptance; cycle-map envelope
following on a converter; B1's 15 to 48 times and B2's 46 times as
expectations; and in round 4: B1 on extracted designs, hierarchical direct
factors on real fronts, reduced bases across mismatch, one-pass IMEX and
fixed two-pass splitting on real structure, DMD starts for driven shooting,
LTE-only multirate on nonlinear toys, exact products on A100 and H100,
lane-major values in a batched refactor on a card, lane width 8 as a default.

### Still unknown (round 4 audit)

ESpice, Gompute's emitted PTX and the real BSIM4 kernel on a datacenter card
(`gpu2` ran ESpice on A100s and an H100 after the audit; its headline
numbers were checked against the raw logs only); an RTX 4060-class card; the
8-byte refactor form; production-model Jacobians on an extracted design, so
every N2 and N3 iteration count; any wall time for a torn-Krylov solve;
emulated rank-k updates; a server host; foundry cards and real bias for
VerA timing; logic 10k beyond its first 60 ps; numerics on the 4.9M-node
grid; S1 with production models and extracted rails; the PLL at matched
accuracy; the dependent claims of US 7,555,416 and all claims of US
6,577,992 and 6,518,742.

## 4. GPU measurements still to run

The first thing to run on any card (build order 8): the bitwise oracle of
the slice's emitted kernels against the host (`tests/kernels.zig`, "gpu
oracle"; `tests/devices.zig`), which sets `oracle_passed` for that card
model in a machine file. Until then the planner places nothing on a card
unless the caller pins it.

| Measurement | Decides | Status |
|---|---|---|
| The slice's kernels on a card, bitwise against the host | `oracle_passed` for the card | not run |
| ESpice on PSP103 decks and on `logic_bsim4_10k` | the H2 post-layout and pre-layout cells beyond one deck | not run (brief 2.6) |
| ESpice's own lane decks | the lane crossover per family | not run |
| Kernel traces (CUPTI) of the recorded decks | which term binds per kernel | not run |
| Two cards: `tran_8192` split by lane range, bytes compared with one card (round 3 plan, item 10) | the multi-card rule | not run |
| ESpice's M0: growth test, two-block hand-off, barrier steps (round 3 plan, item 6) | the chain-step field; G2; ordering for depth | not run |
| The rest of the 20 recorded decks on a card and on its own host (round 3 plan, items 2 and 3) | every ESpice-model cell of the win table | a few decks run by `gpu2` (brief 2.6) |
| An RTX 4060-class card | H1's numbers on the reference laptop's class | not run |
| HIP on an AMD card | whether the HSACO runs at all (Gompute's HIP never ran on AMD) | not run |
| The 8-byte refactor form | the pair-lane price ESpice's model row prices | not run |
| Emulated rank-k updates of the real front shapes (k of 24 to 741) | B3 on H1 | not run |
| F1's and G1's solve forms on a card for real factors | the solve-form default on a card | stand-in only |
| ESpice's single-call time on a datacenter card | the free-lane count of the H2 rule | not run |

## 5. Prior art, facts only

Four patents sit close to registered ideas. As build brief 2.5 states them:
US 7,555,416 (linear networks solved apart from nonlinear cells, in
relaxation form) near the torn-Krylov solver; US 8,437,988 (event detection
followed by a joint solve for the state and the crossing time) near B5's
event location; US 6,518,742 (warped multi-time) near S4; US 6,577,992
(shared evaluation at identical states) near P2. On 2026-12-19 Google
Patents displayed 7,555,416 as "Expired - Fee Related" (lapse dated
2017-06-30), 8,437,988 as "Active" (adjusted expiration 2031-12-10), and the
other two as expired; the page calls its status an assumption, not a legal
conclusion. Only independent claims were read, and the search was not a
clearance search. B5 as registered has no joint solve for the crossing
time; a failed check at a located event rejects the step and lands on the
event by clipping (decision 6.12; `src/events/locate.zig`). The owner has
decided to proceed (decision 6.10, docs/DECISIONS.md). This file draws no
legal conclusion.

## 6. Run in this repository

Kill experiments run with the core itself on this host (2 vCPUs, no card),
plan phase 7 (the `remaining` builder), each against the bench's cases that
stand in for the decks its line names (round 1's, round 2's and ESpice's
decks are not in this repository):

| Item | Run on | Verdict | Numbers |
|---|---|---|---|
| 6, P1 | the bench's BSIM4 and square-law pre-layout cases (BENCH 19) | dead at exact bits on BSIM4 | 0.06 to 4.7% of BSIM4 evaluations skipped (line: 30%); 79.6% on the square-law transient, whose evaluation costs about 4 ns |
| 6, P2 | the same | kept, pinned only | duplicates 24.6% (transient chain), 42% (5,000-stage operating point), 9% (sweeps), line 30%; selection and copies 4.8% of an evaluation at 1,000 instances, 17 to 21% at 5,000 or 64 lanes, line 10%; wall 12 to 24% less on single BSIM4 circuits, 8 to 11% more on sweeps |
| 7, P4 | the bench's cold starts (BENCH 20) | keep; chosen for dear devices | BSIM4: 6.1 to 18.9 times fewer evaluations (line: 3), 2.7 to 9.7 times less wall, largest component one unknown; square law: slower where plain Newton takes 5 iterations |
| 4, B4 | `ensemble_op`, the BSIM4 sweep, a chain at its switching point (BENCH 21) | keep, pinned | 0% of lanes left the shared factor (line: 10%); level variance ratio 0.21 (line: 0.25); 3.4 and 19.7 times less wall |

Not run here, and why: nested dissection against METIS (decision K14) needs
a multilevel partitioner this repository does not have; B5's located
against landed events at matched accuracy needs ESpice's `d2_plain` and
`d2_twin`; A6's StrongARM latch needs a latch deck with BSIM4 noise and a
1,000-lane transient-noise run; S4's ring VCO needs S4's body (known gap
`warped_envelope`); every hook's line needs its hook built, or a card, or
a deck this repository lacks (section 2). The torn-Krylov solver's time
test ran earlier (docs/BENCH.md section 16).

What was computed here before: the elimination-game counts behind the nested
dissection check (`tests/known_gaps/fill_pairs.py`: on 16, 24 and 32 square
grids a geometric dissection takes 0.51, 0.41 and 0.35 of the natural
order's multiply-add pairs) and the step bound of the grid-policy check,
worked from ngspice's formula (`tests/known_gaps/time.zig`).
