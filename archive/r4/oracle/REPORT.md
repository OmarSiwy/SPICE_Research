# Round 4, lane `oracle`: real decks, a production model, a real simulator, real time

Everything below is **measured here** unless labelled otherwise: ngspice 45.2, one shared 2-core Xeon (2.30 GHz, AVX-512, no GPU), single-threaded build. ngspice's phase timers are wall-clock (`CLOCK_MONOTONIC`, `src/misc/misc_time.c`), so every time is indicative; ratios inside one run are the result. The 1k runs had the machine nearly to themselves (wall = CPU within 5%); the 10k runs ran under a load average of 3 to 4 (wall up to 2x CPU).

## 1. The simulator

- No PyPI wheel bundles ngspice (`ngspice`, `libngspice`, `pyngspice`, `ngspyce` do not exist; `inspice` and `PySpice` are pure Python). Built from source.
- Source: `github.com/ngspice/ngspice`, tag `ngspice-45.2`, commit `724dc77`. ESpice's docs name ngspice 45 as its reference dialect.
- Configure: `--disable-debug --without-x --with-readline=no --enable-klu --disable-xspice --disable-cider --disable-osdi --disable-openmp`. gcc 13.3.0, `CFLAGS=-O2 -s` plus warnings. No OpenMP: one thread.
- Two binaries. `ng/bin/ngspice` is the unmodified build (fixtures, step counts, operating points). `ng-instr/ngspice` adds `scripts/instr.patch` (86 lines): a per-device-type timer around each `DEVload` and around `SMPclear` in `CKTload`, and two counters in `b4ld.c` (instances visited, bypass taken, split by DC/transient and predictor iterate/other). It changes no arithmetic; step and iteration counts are identical in both binaries. The source tree in the workspace is left patched.
- Solvers: Sparse 1.3 (ngspice's default) and KLU (`.option klu`; `klu_defaults`, so BTF plus AMD, `klu_refactor` after the first factor).
- Defaults that matter: `reltol=1e-3`, `trtol=7`, trapezoid, **bypass off** (`cktntask.c:106`).

## 2. Decks

| Set | What | Sizes run |
|---|---|---|
| Post-layout | `external/spice-bench/postlayout/gen.py` from the conformance repository (commit `c7be64c`), families chain, ring, logic, sram, BSIM4 (LEVEL=54, the corpus card) | 1k and 10k transistors, all eight decks |
| Pre-layout twins | The same eight decks with every extracted R and C removed and every pin and rail node merged (`scripts/strip_parasitics.py`): same cells, sources, `.tran` | 1k and 10k |
| Small analog, from the corpus | `tran/bench_ngspice_mosamp.sp` (MOS2, 25 unknowns, the deck's own gear and tight tolerances), `regression/ota_buffer_large_step.sp` (sky130 PDK BSIM4 card, 55 unknowns), `op/nodeset_latch.sp` (BJT latch) | as shipped |
| Operating-point baselines | `scripts/gen_op.py`: single inverter chains of 50 to 10,000 stages with the same BSIM4 card and cell, input at 0 V and at 0.45 V; cross-coupled pairs; a NAND latch; `gen.py --sram-state unseeded` | 100 to 20,000 transistors |
| Step counts | ESpice's `rc_pulse_edges.sp` (52 edges), and the 1k chain and logic decks with the 2 ps step cap lifted | |

Unknown counts equal ESpice's recorded ones exactly (4,521 / 4,295 / 3,967 / 1,741 at 1k; 44,925 / 44,129 / 38,619 / 17,053 at 10k), accepted points are ESpice's steps plus one (532 / 1,014 / 775 / 529), and iterations per step agree to two decimals at 1k (2.03, 2.01, 2.53, 2.06) and within 0.01 on chain, ring and sram at 10k. ESpice does reproduce ngspice's iterates on its bench decks.

**A property of these decks nobody had recorded.** With the corpus BSIM4 card the gates are slow and the signal dies: in the chain deck stage 0 takes about 150 ps to fall, stage 2 swings partly, stage 5 never moves. Over the whole run, the share of nodes that move less than 1 mV is 88% (chain), 47% (ring), 48% (logic), 0% (sram, though only 11% swing more than 0.5 V). Pre-layout 1k decks, all nodes saved. Combined with the 2 ps step cap in every `.tran` card, this is why every deck shows 2.0 iterations per point and no rejection.

## 3. Where the time goes

Shares of ngspice's transient time. "BSIM4" and "R,C" are `DEVload` time by device type, "clear" is `SMPclear` plus zeroing the right-hand side (all three are inside ngspice's "load time"); "LTE" is its truncation-error pass; "other" is the remainder (state rotation, convergence test, output). OP share = operating point inside the `tran` command over operating point plus transient. Ladder: P plain Newton, G dynamic gmin stepping, T true gmin stepping.

### 3.1 Pre-layout (8 decks, 2 solvers)

| Deck | Solver | n | pts | it/pt | tran s | BSIM4 | clear | factor | solve | LTE | other | OP it | OP share | Ladder |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| chain 1k | KLU | 505 | 532 | 2.01 | 0.77 | 87.6% | 0.1% | 1.6% | 1.1% | 4.1% | 5.4% | 31 | 2.6% | P |
| chain 1k | Sparse | 505 | 532 | 2.01 | 0.79 | 87.9% | 0.5% | 0.7% | 0.9% | 4.0% | 5.9% | 31 | 2.6% | P |
| ring 1k | KLU | 485 | 1,014 | 2.00 | 1.42 | 87.6% | 0.1% | 1.8% | 1.1% | 3.9% | 5.4% | 143 | 6.3% | G |
| ring 1k | Sparse | 485 | 1,014 | 2.00 | 1.96 | 86.7% | 0.8% | 1.8% | 1.0% | 4.5% | 5.0% | 326 | 8.0% | G, T |
| logic 1k | KLU | 597 | 775 | 2.37 | 1.75 | 84.7% | 0.1% | 4.4% | 1.0% | 3.5% | 6.1% | 41 | 2.3% | P |
| logic 1k | Sparse | 597 | 775 | 2.37 | 1.96 | 76.8% | 2.7% | 9.6% | 1.7% | 3.4% | 5.6% | 41 | 1.9% | P |
| sram 1k | KLU | 367 | 529 | 2.02 | 1.02 | 85.1% | 0.1% | 2.2% | 0.6% | 3.8% | 7.9% | 19 | 3.0% | P |
| sram 1k | Sparse | 367 | 529 | 2.02 | 1.13 | 82.2% | 1.8% | 3.2% | 0.8% | 3.7% | 8.2% | 19 | 3.5% | P |
| chain 10k | KLU | 5,005 | 270 | 2.00 | 5.74 | 78.5% | 0.1% | 1.3% | 1.0% | 7.2% | 11.8% | 31 | 5.2% | P |
| chain 10k | Sparse | 5,005 | 270 | 2.00 | 13.1 | 73.5% | 0.5% | 1.3% | 1.8% | 8.9% | 14.1% | 31 | 6.8% | P |
| ring 10k | KLU | 4,997 | 514 | 2.00 | 12.6 | 78.9% | 0.1% | 1.5% | 1.1% | 7.0% | 11.3% | 143 | 7.5% | G |
| ring 10k | Sparse | 4,997 | 514 | 2.00 | 31.2 | 72.3% | 1.1% | 3.0% | 2.5% | 7.7% | 13.4% | 325 | 20.6% | G, T |
| logic 10k | KLU | 5,826 | 390 | 2.71 | 18.2 | 80.6% | 0.1% | 3.7% | 1.2% | 5.2% | 9.1% | 43 | 7.7% | P |
| logic 10k | Sparse | 5,826 | 390 | 2.71 | 68.8 | 51.9% | 6.8% | 20.8% | 7.7% | 5.4% | 7.4% | 43 | 4.3% | P |
| sram 10k | KLU | 3,455 | 529 | 2.01 | 15.4 | 79.9% | 0.1% | 2.7% | 0.7% | 6.5% | 10.2% | 19 | 11.3%* | P |
| sram 10k | Sparse | 3,455 | 529 | 2.01 | 51.3 | 68.8% | 2.0% | 7.0% | 2.2% | 8.7% | 11.3% | 19 | 20.7%* | P |

*ngspice's nodeset handling, see 3.4.

Small analog decks (corpus, their own options): `bench_ngspice_mosamp` 100,663 points, 56 rejected, 2.31 it/pt, device load 64.9% (MOS2), factor 6.8%, solve 3.5%, LTE 9.2%, 1.54 s (ESpice-measured in ESpice: 100,613 steps, 2.14 it/step, evaluation 68%; ESpice recorded ngspice at 1.57 s). `ota_buffer_large_step` (sky130 card): 5,014 points, 0 rejected, 2.01 it/pt, BSIM4 68.4%, factor 9.7%, solve 3.5%.

**Verdict on "pre-layout: evaluation dominates (inferred, not timed)": confirmed, now timed.** Device evaluation is 85 to 88% of the transient at 1k and 78 to 81% at 10k with KLU, 65 to 68% on two real analog decks. The linear solve (factor plus solve) is 2 to 6% with KLU. With Sparse 1.3 it reaches 28.5% on the 10k logic block, which is a property of that solver, not of pre-layout circuits.

### 3.2 Post-layout

| Deck | Solver | n | nnz(A) + fill | pts | it/pt | tran s | BSIM4 | R,C | clear | factor | solve | LTE | other | OP it | OP share | Ladder |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| chain 1k | KLU | 4,521 | 66,010 | 532 | 2.03 | 2.16 | 36.4% | 20.8% | 0.4% | 19.3% | 4.0% | 9.0% | 10.0% | 63 | 5.4% | P |
| chain 1k | Sparse | 4,521 | 68,436 | 532 | 2.03 | 6.78 | 14.3% | 9.4% | 18.5% | 36.5% | 12.2% | 4.1% | 5.0% | 63 | 5.7% | P |
| ring 1k | KLU | 4,295 | 67,090 | 1,014 | 2.01 | 4.26 | 34.8% | 21.9% | 0.4% | 18.8% | 4.3% | 9.1% | 10.4% | 159 | 7.7% | G |
| ring 1k | Sparse | 4,295 | 69,788 | 1,014 | 2.01 | 11.4 | 14.1% | 8.2% | 17.3% | 40.3% | 11.8% | 3.6% | 4.6% | 54 | 4.0% | P |
| logic 1k | KLU | 3,967 | 101,842 | 775 | 2.53 | 6.69 | 27.2% | 10.2% | 0.3% | **48.1%** | 4.0% | 4.0% | 6.1% | 201 | 8.1% | G |
| logic 1k | Sparse | 3,967 | 115,117 | 775 | 2.53 | 42.0 | 6.3% | 2.6% | 5.8% | **74.4%** | 8.1% | 0.9% | 1.9% | 35 | 3.5% | P |
| sram 1k | KLU | 1,741 | 48,818 | 529 | 2.06 | 1.89 | 43.7% | 3.8% | 0.2% | **41.4%** | 2.5% | 3.2% | 5.0% | 19 | 5.3% | P |
| sram 1k | Sparse | 1,741 | 50,245 | 529 | 2.06 | 6.91 | 13.0% | 1.5% | 7.6% | **68.0%** | 6.7% | 1.1% | 2.1% | 19 | 3.4% | P |
| chain 10k | KLU | 44,925 | 670,254 | 270 | 2.03 | 21.8 | 27.3% | 27.7% | 0.5% | 14.6% | 5.4% | 12.7% | 11.8% | 193 | 30.3% | G |
| ring 10k | KLU | 44,129 | 731,402 | 514 | 2.01 | 43.5 | 28.1% | 26.3% | 0.4% | 16.0% | 5.8% | 12.4% | 10.9% | 185 | 13.4% | G |
| sram 10k | KLU | 17,053 | 904,430 | 529 | 2.08 | 113 | 22.3% | 3.5% | 0.2% | **62.4%** | 3.5% | 3.5% | 4.7% | 19 | 46.2%* | P |
| logic 10k, first 60 ps | KLU | 38,619 | 1,708,966 | 70 | 2.44 | 33.4 | 8.5% | 4.2% | 0.1% | **78.5%** | 2.5% | 2.0% | 4.3% | 204 | see 3.4 | G |

Not obtained: the full 500 ps window of logic 10k with KLU (stopped at 330 s wall), and every 10k post-layout deck with Sparse 1.3 (all four stopped at 330 s; chain and ring finished only their stand-alone operating point, in 85 s and 97 s).

Per-iteration costs (ms, KLU against Sparse 1.3, 1k decks, quiet machine): refactor 0.39 / 2.29 (chain), 0.39 / 2.25 (ring), 1.64 / 15.95 (logic), 0.72 / 4.32 (sram); solve 0.08 / 0.77, 0.09 / 0.66, 0.14 / 1.74, 0.04 / 0.43. KLU at 10k (under load): refactor 5.8 (chain), 6.7 (ring), 64 (sram), 153 (logic). ESpice-measured, one laptop P-core, for the same decks: 0.244, 0.315, 1.13, 0.469 at 1k and 3.08, 3.90, 20.9 at 10k. ngspice's original-plus-fill count under KLU is 8 to 21% above ESpice's recorded L+U at 1k and 2 to 19% above at 10k.

**Verdict on "post-layout with dense fill: the host LU is at least 50 to 76% of wall" (ESpice-measured, in ESpice): confirmed on a second simulator for the thick decks, and narrowed.**

- Thick decks (logic, sram): the factor alone is 62% and 79% of the transient at 10k with KLU (66% and 81% with the solve), 41 to 48% at 1k; with Sparse 1.3 at 1k it is 68 to 74% (80 to 88% with solve and clear).
- Thin decks (chain, ring) are **not** LU-bound: factor plus solve is 20 to 23% with KLU. In ngspice the transient there is BSIM4 27 to 36%, restamping the extracted R and C 21 to 28%, LTE 9 to 13%, bookkeeping 10 to 12%. Stamping linear elements costs 20 to 110 ns per element per iteration and, at 10k, as much as all BSIM4 evaluation. ESpice already stamps them once (`g_base`, `c_base`); the new core must too.
- The solver matters more than the split suggests: Sparse 1.3 is 2.7 to 6.3x slower than KLU on the whole transient of the 1k post-layout decks, and its `SMPclear` alone is 6 to 18% of the run.

BSIM4 evaluation, ngspice's C model including its stamps: 0.62 to 0.90 us per instance per iteration at 1k, 0.83 to 1.3 us at 10k with KLU (up to 3.2 us under load).

### 3.3 Newton iterations and rejections

- With the decks' 2 ps cap: 2.00 to 2.08 iterations per accepted point on chain, ring and sram, 2.37 to 2.71 on logic (2.44 in logic 10k's first 60 ps; ESpice records 2.86 over the whole window). **Zero rejected points on all 28 capped runs.**
- Cap lifted (`tmax` = 1 ns), 1k decks: 2.6 to 2.9 iterations per point; rejected per accepted 0 of 61 (chain), 10 of 425 = 2.4% (logic, trapezoid), 13 of 432 = 3.0% (logic, gear).
- Tight tolerances (`reltol=1e-6 abstol=1e-15 vntol=1e-9 chgtol=1e-17`): 148 of 830 = 18% rejected on the pre-layout chain, 159 of 1,464 = 11% on the RC pulse deck.
- Corpus analog: 56 of 100,607 rejected (mosamp), 0 of 5,014 (OTA).

### 3.4 The operating point

Inside the `tran` command, OP share of (OP + transient):

| Deck | ngspice 45.2 + KLU | ESpice-measured |
|---|---|---|
| chain 10k post | 30.3%, 193 iterations, plain Newton fails, dynamic gmin stepping | 30%, 78 iterations, 14 full factors |
| ring 10k post | 13.4%, 185 iterations, dynamic gmin | not recorded |
| logic 10k post | stand-alone OP 44.8 s and 86.4 s in two runs, 204 iterations, dynamic gmin, **85% of it in the factor**; about 30% of a full 500 ps run if the transient continues at the first 60 ps's rate (extrapolated) | 23% (11.0 s in factors) |
| sram 10k post | 46.2%, 19 iterations, plain | 3% |
| pre-layout 1k / 10k | 1.9 to 8.0% / 4.3 to 7.7% (ring with Sparse 20.6%) | not recorded |

- The sram figure is an ngspice artefact: 65.3 s of the 67.2 s stand-alone OP is "load", while BSIM4 evaluation totals 1.1 s over both operating points of that run (39 load calls). `CKTload` calls `ZeroNoncurRow` for every `.nodeset` node, and that function walks every circuit node (`cktload.c`), so 3,400 nodesets on 17,053 nodes cost seconds per iteration. Do not read 46% as solver work, and make nodeset handling O(nodesets) in the new core.
- The linear solver changes the path. Same deck, same options: ring 1k pre-layout 143 iterations (KLU, dynamic gmin succeeds) against 326 (Sparse, dynamic gmin fails, true gmin finishes); logic 1k post-layout 35 (Sparse, plain) against 201 (KLU, gmin); ring 1k post-layout 54 against 159.
- Sparse 1.3 on the 10k post-layout operating point: chain 85 s for 98 iterations (reorder 35 s, factor 39 s), ring 97 s for 364 iterations; KLU 5.0 s and 5.7 s.
- So ESpice's "23 to 44% on three 10k decks" is of the right size for chain and logic on ngspice too; the range is deck- and solver-specific, and where the factor is thick the OP is factor-bound, not evaluation-bound.

### 3.5 Bypass

ngspice's BSIM4 bypass is tolerance-keyed (`reltol`, `vntol` on the terminal voltages and currents), off by default, and never applies to the predictor iterate (`MODEINITPRED`).

| Deck (KLU) | Predictor iterate, share of all instance evaluations | Bypassed with `bypass=1`, share of all | Share of eligible | Iterations off to on |
|---|---|---|---|---|
| chain 1k pre | 49.5% | 20.1% | 40% | 1,068 to 1,071 |
| logic 1k pre | 39.4% | 32.4% | 53% | 1,835 to 1,963 |
| sram 1k pre | 47.8% | 15.7% | 30% | 1,066 to 1,102 |
| ring 1k pre | 49.3% | 17.1% | 34% | 2,029 to 2,052 |
| chain 1k post | 48.4% | 14.9% | 29% | 1,078 to 1,094 |
| logic 1k post | 38.8% | 27.8% | 45% | 1,958 to 1,992 |
| sram 1k post | 42.0% | 27.1% | 47% | 1,088 to 1,255 |
| sram 10k post, 200 ps | 34.5% | 46.0% | 70% | 214 to 307 |

- Time, off against on, two back-to-back repetitions, minimum of each: pre-layout transient 0.759 to 0.662 s (chain), 1.612 to 1.386 s (logic), 0.922 to 0.806 s (sram): **13 to 14% faster**. Post-layout: inside the noise (chain +29%, sram +3%, logic -17%).
- The predictor iterate is 37 to 50% of all BSIM4 evaluations across 28 runs and is never bypassed.
- On the chain deck 88% of nodes never move by 1 mV, yet only 40% of eligible evaluations bypass: solver noise of microvolts on idle nodes sits at the `vntol` floor.

## 4. Baselines for round 3's candidates

### 4.1 Cold operating point (for P4)

Total Newton iterations of a stand-alone `op`; every iteration evaluates every instance once, so this is evaluations per instance. Sparse / KLU where they differ.

| Circuit (BSIM4, pre-layout) | Iterations | Path |
|---|---|---|
| Chain, 50 stages, input 0 V | 31 | plain |
| Chain, 200 | 82 | plain |
| Chain, 1,000 | 390 / 291 | plain fails, dynamic gmin |
| Chain, 2,000 | 415 / 315 | dynamic gmin |
| Chain, 10,000 | 552 / 454 | dynamic gmin (13.5 to 19.9 s) |
| Chain, 50, input 0.45 V | 57 | plain |
| Chain, 200, input 0.45 V | 1,511 | dynamic gmin |
| Chain, 1,000 / 2,000 / 10,000, input 0.45 V | 2,081 to 2,180 / 2,066 to 2,166 / 2,366 to 2,463 | dynamic gmin fails, true gmin |
| Cross-coupled pair, no nodeset | 6 (lands on the metastable point, 0.4644 V on both nodes) | plain |
| Cross-coupled pair, nodeset | 5 | plain |
| NAND latch in hold | 11 (metastable, 0.4522 V) | plain |
| 100 and 1,000 cross-coupled pairs | 6 | plain |
| SRAM unseeded, 1k pre | 194 / 79 | gmin / plain |
| SRAM unseeded, 10k pre | 26 | plain |
| SRAM unseeded, 1k post | 58 / 160 | plain / gmin |
| SRAM unseeded, 10k post | 58 / 48 | plain; the two solvers' answers differ by 1.4 mV on a bit line |
| `gen.py` decks, 1k pre and post | 19 to 63 plain; 143 to 326 (ring) | |
| `gen.py` decks, 10k post, KLU | 185 to 204 (chain, ring, logic) | dynamic gmin |

Against round 3's toy table (4 to 9 for P4; 92 to 1,531 or failure for a ladder):

- The toy's ladder range is the right order of magnitude: real ngspice needs 31 to 552 evaluations per instance on chains with a logic-level input and up to 2,463 with the input in the gain region.
- The toy **understated the incumbent on short chains**: plain Newton with ngspice's real limiting converges at 50 and 200 stages (31 and 82), where the toy's plain Newton and its ported limiter failed.
- Depth does cost the incumbent: 31, 82, 291 to 390, 454 to 552 at 50, 200, 1,000, 10,000 stages. P4's claimed independence of depth is the part worth testing with a real model.
- Latches are cheap for the incumbent (5 to 11) and it lands on the metastable point without a nodeset; P4 has nothing to gain there.
- What P4 could buy is bounded by the OP's share: 2 to 8% of analysis time on pre-layout decks at 1k, 4 to 8% at 10k, 13 to 30% on thin post-layout 10k decks. On thick post-layout decks the OP is 85% factor, so fewer evaluations buy nothing there.

### 4.2 Steps on a pulse-edge deck (for B5)

| Deck | Method | Accepted | Rejected | Newton iterations |
|---|---|---|---|---|
| `rc_pulse_edges` (52 edges) | trapezoid | 584 | 1 | 1,168 |
| | gear | 584 | 1 | 1,168 |
| ESpice-measured, same deck | trapezoid / TR-BDF2 | 583 / 165 | | 1,168 / 664 |
| chain 1k pre, cap lifted | trapezoid / gear | 61 / 64 | 0 / 2 | 159 / 173 |
| logic 1k pre, cap lifted | trapezoid / gear | 425 / 432 | 10 / 13 | 1,171 / 1,185 |
| chain 1k post, cap lifted | trapezoid / gear | 61 / 66 | 0 / 0 | 173 / 184 |
| logic 1k post, cap lifted | trapezoid / gear | 416 / 445 | 4 / 1 | 1,211 / 1,277 |

- ngspice's trapezoid reproduces ESpice's 583 steps and 1,168 iterations. Gear gives the identical count: on an edge-dominated deck the integration formula is not what sets the step count; the restart after each of the 104 breakpoints is (about 5.6 steps per corner). That is the mechanism B5 removes, so the comparison to make is restart policy, not trapezoid against gear. On the BSIM4 decks gear needs 1 to 7% more steps than the trapezoid.
- Error of ngspice's trapezoid on that deck against the analytic solution: 1.94 mV at default tolerances (ESpice quotes 1.9 mV for its own), 0.157 mV at `reltol=1e-6` with 2.5x the steps. TR-BDF2's 165 steps came with 3.8 mV (ESpice-measured), so matched accuracy is still the open comparison.

## 5. Oracle fixtures

`/home/claude/work/r4/oracle/fixtures.json` holds, for three decks, the operating point at the saved nodes, every saved waveform at nine times, and the movement under other options. All from the unmodified ngspice 45.2 binary; full ASCII rawfiles are in `raw/fx_*.raw` and `raw/dbg_*.raw`.

| Fixture | Deck and options | Operating point | Samples at t = k T/8, k = 0..8 |
|---|---|---|---|
| `rc_pulse_edges` | ESpice's asset, defaults, Sparse 1.3, 584 points, T = 53 us | v(out) = 0 | v(out): 0, 0.411860, 0.399502, 0.674841, 0.470334, 0.320472, 0.630995, 0.530572, 0.281314 |
| `prechain_bsim4_1k_active` | `pre_chain_bsim4_1k.sp` saving stages 0, 1, 2, 5, defaults, Sparse 1.3, 532 points, T = 1 ns | v(c0s0) = 1, v(c0s1) = 0, v(c0s9) = 3.075e-9, v(c0s24) = 1 | v(c0s0): 1, 0.440303, 0.048666, 0.488665, 0.912934, 0.344927, 0.045738, 0.461329, 0.907863. v(c0s1): 0, -0.119099, 0.211478, 0.813334, 0.441060, -0.006374, 0.423269, 0.906795, 0.529755 |
| `postsram_bsim4_1k` | `sram_bsim4_1k.sp`, `klu`, 529 points, T = 1 ns | v(wl0_20) = 1, v(bl0_0) = 2.005e-9, v(blb0_0) = 0.7483403, v(bl1_0) = 0.7483395 | v(bl0_0): 0, 0, 0, 0.001766, 0.321762, 0.780456, 0.847896, 0.793985, 0.734112. v(bl1_0): 0.748340, 0.748340, 0.748340, 0.762292, 0.877328, 1.006061, 1.156546, 1.158755, 1.147104 |

How far the answers move (largest difference over the union of both time grids, linear interpolation, which itself adds error on coarse grids):

| Deck | Change | Largest difference |
|---|---|---|
| RC pulse | default against the analytic solution, at ngspice's own points | 1.94 mV |
| RC pulse | `reltol=1e-6` set against the analytic solution | 0.157 mV |
| pre-layout chain, active nodes | Sparse 1.3 to KLU | 2.4e-14 V |
| | trapezoid to gear | 1.2 mV |
| | default to the tight set (830 points) | 1.1 mV |
| | **the deck's 2 ps cap lifted, default tolerances (61 points)** | **105 mV** |
| post-layout sram | KLU to Sparse 1.3 | 1.4 uV |
| | trapezoid to gear | 2.6 mV |
| | `reltol=1e-4` / `reltol=1e-5 abstol=1e-14 vntol=1e-8` | 1.4 mV / 1.6 mV |
| | the tight set | **OP takes 2,226 iterations instead of 19 and lands 61 mV away on the floating bit lines (0.6877 V against 0.7483 V); the transient aborts at 40 fs with "timestep too small"** |

So ESpice's warning holds and is stronger than stated: at defaults ngspice is a 1 to 3 mV oracle on these decks only because their `.tran` cards cap the step at 2 ps; without the cap it is a 0.1 V oracle; at 1e-6 it is 0.16 mV from an analytic answer on a linear RC and cannot run the post-layout SRAM at all. Nodes held only by leakage (precharged bit lines with the precharge off) have no tolerance-independent operating point.

## 6. Candidates

None proposed; this lane reports measurements. Two requirements for the core fall out of them and are listed in DELTA.md as hooks (O1 linear-element stamps kept once; O2 nodeset handling linear in the nodesets). Both are exact class and both are already ESpice practice or trivial; neither has an ESpice verdict to reopen.

## Experiments

| Script | What it measures | Key numbers | Run time |
|---|---|---|---|
| `scripts/strip_parasitics.py` | Builds the pre-layout twin of a `gen.py` deck | 16 decks | under 1 s |
| `scripts/run.py` | Wraps a deck with `op`, `rusage all`, `tran`, `rusage all`; runs ngspice; parses statistics, ladder messages, instrumentation lines into `raw/TAG.json` | all runs | per run 0.2 s to 330 s |
| `scripts/instr.patch` | Per-device-type load time, clear time, BSIM4 instance and bypass counters | section 3 | no measurable overhead |
| `scripts/batch2.sh`, `batch2b.sh` | 10k decks, KLU and Sparse 1.3 | section 3 | about 55 min wall under load |
| `scripts/batch3.sh` | Operating-point baselines (38 runs), step counts (12), bypass (12), fixtures (9), corpus analog (4) | sections 3.5, 4, 5 | about 20 min |
| inline loops (in this report's command history: batch 1, the A/B bypass pairs, `dbg_*`, `all_pre_*`) | 1k split, bypass timing, node activity | sections 2, 3 | under 3 min each |
| `scripts/gen_op.py` | Chain, latch, latch-array decks | section 4.1 | under 1 s |
| `scripts/table.py` | Tables from `raw/*.json` | | under 1 s |
| `scripts/fixtures.py` | `fixtures.json` and the movement table | section 5 | about 5 s |

Raw outputs: `/home/claude/work/r4/oracle/raw/` (`TAG.sp` wrapper deck, `TAG.log`, `TAG.json`, `TAG.raw`), 151 runs, 156 MB. Build logs: `autogen.log`, `configure.log`, `make.log`, `make-instr.log`.

Limits. One machine, one thread, wall-clock timers, other agents running. Eight synthetic post-layout decks from one generator with one BSIM4 card whose gates barely switch; two real analog decks. The logic 10k split covers the first 60 ps only. Sparse 1.3 gave no 10k post-layout transient. Bypass timing on post-layout decks is inside the noise. ngspice restamps linear elements and uses `klu_refactor` without partial pivoting; neither is how the new core will work, so the shares are a second witness to ESpice's, not a prediction for the new core.

## Sources

Opened (local source or files, this session):
- ngspice 45.2 source: `src/spicelib/analysis/cktload.c`, `cktop.c`, `dctran.c`, `cktntask.c`, `cktsopt.c`; `src/spicelib/devices/bsim4/b4ld.c`; `src/misc/misc_time.c`; `src/maths/KLU/klusmp.c`.
- Conformance repository (commit `c7be64c`): `external/spice-bench/postlayout/gen.py`; `tests/netlist/tran/bench_ngspice_mosamp.sp` and its `expected.json`; `regression/ota_buffer_large_step.sp`; `op/nodeset_latch.sp`; `convergence/bench_mos_latch_ladder.sp` (read, not run).
- ESpice development: `docs/perf_research/02-baseline.md`, `03-rspice.md` (grep), `README.md` (grep), `dev/research/per-step-speed.md` (parts), `TODO.md` Part B (parts), `src/tests/stepmachine.zig`, `stepmachine.assets/rc_pulse_edges.sp`.
- Round 3: `audit/AUDIT.md` section 5, `prelayout/REPORT.md` section 3.
- The build brief, sections 2.0 to 2.6.

Seen but not read: the ngspice manual; `docs/perf_research/13-implementation.md`, `04-levers-cpu.md`.

Not verified: why the corpus BSIM4 card switches so slowly (not investigated); ESpice's activity census against the node-swing numbers here; any ngspice build with OpenMP or XSPICE.
