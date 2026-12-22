# Round 4 audit

Auditor: independent agent, 19 December 2026. Scope: the eight round-4 lanes under `round4/`. A ninth lane, `gpu2` (building the owner's simulator for a card), started during the audit and is **not covered**. Nothing new is proposed here.

Method. Scripts were copied into `audit/<lane>/` and run with `python3 -I -B`, one chain at a time, at load 1.0 to 1.5. No lane file was written. VerA was rebuilt from the read-only tree on Zig 0.17.1; the ten sky130 designs were rebuilt from raw SPEF and DEF; ngspice runs used the lane's binaries. No Modal call, no GPU. Drivers and logs: `audit/<lane>/run_*.sh`, `cmp_*.py`, `rc_exact.py`.

Not rerun: `gpu` (files only, as instructed); `oracle` 10k decks except chain and the SRAM operating point; the 4.9M-node grid (3 GB); Krylov draws other than D0, D3, D5; VerA's test steps; PLL configurations other than N = 16.

## 1. Rerun

| Lane | Rerun | Verdict |
|---|---|---|
| `models` | VerA built; three devices regenerated; four bench builds | Generated Zig **byte-identical**. BSIM4 counts, field tables, history pairs, signatures, runs per batch exact; BSIM4 time ratios within 2%. **PSP103 ratios do not reproduce** (row 1) |
| `oracle` | 65 ngspice runs (58 with a lane counterpart); `fixtures.py`; my own analytic RC check | Every count identical (unknowns, fill, iterations, points, rejections, ladder messages, bypass counters); `fixtures.json` identical. Shares move 1 to 8 points with load |
| `bigdesigns` | ten designs from raw data; `struct` on all; Krylov on 16 design-draws; `n3x` on three; public matrices; the 76k grid | Element lists, every structural field, every iteration count and gain identical, including caravel_core (N2 35 iterations, 17.5x; N3i 43, 29.9x) |
| `crossfield2` | all six scripts | Identical except timing lines; `y5b_devfree.py`, whose log the lane did not save, reproduces its table |
| `hardware2` | PTX and assembler scripts; CPU bench rebuilt | Outputs and cubins identical apart from path strings; bench in row 6 |
| `dynamics` | 16 multirate runs; PLL N = 16, five methods | Work counts identical; error ratios identical once the reference is made at the default tolerance (row 8) |

Mismatches (stated, then observed):

| # | Lane | Stated | Observed | Weight |
|---|---|---|---|---|
| 1 | `models` DELTA 3, 4, 7 | PSP103 values-only over dual 0.54 to 0.65; (`eval`+`q`)/`evalQ` 2.05 to 2.08; dual `evalQ` 1.45 to 1.48 us | **0.67 to 0.72; 1.89 to 1.96; 1.31 to 1.37 us**, three runs, one with the lane's own binary. Its dual timings were taken under load | changes a number |
| 2 | `models`; `bigdesigns` DELTA | `out_bsim4va_time.txt`; "seven designs" | written by a build older than the final `bench.zig` (no quoted number differs); six designs | cosmetic |
| 3 | `bigdesigns` | "a 1% spread gives a largest block of 4,395" | in no log or script; reproduced only for the lognormal draws (92 to 4,395) | unsupported |
| 4 | `bigdesigns` DELTA | N2 "17-42 iterations" | 49 and 81 under stress on the memory arrays | omission |
| 5 | `oracle` | bypass buys 13 to 14%; factor 48.1% (logic 1k); OP share 30.3% (chain 10k) | 8 to 15%; 55.7%; 26.1% | load |
| 6 | `hardware2` | width 8 over 4: 1.23 / 1.05 / 0.91 | 1.24 / 1.04 / 0.81 in L1; beyond L2 `diode` 1.18 (stated 0.93) | load |
| 7 | `hardware2` "Refuted" | round 3's 12.4x "not found" | it opened slides; the paper (OSTI 1804644) has 12.4x, for the partitioned inverse | wrong verdict |
| 8 | `dynamics` | error ratios: chains 0.73, sample-and-hold 4.26, ring 0.42 | exact with a reference made at the default `VNTOL`; 0.88, 6.14, 0.83 with one made under `VNTOL=1e-4` (the cache inherits it) | trap; no verdict changes |
| 9 | `gpu` | knees "about 340, 480, 80"; "brief had 1.78-3.92" ps | 303, 453, 40 by its own formula; the price is ESpice's model row, not the brief's | approximate |
| 10 | `references` | 8,437,988: "the quadratic is in dependent claims" | they recite polynomial interpolation without an order | wording |

Extra checks that confirm: ngspice's trapezoid error against the exact response is 1.943 mV at defaults and 0.157 mV at 1e-6. The SRAM 10k operating point takes 19 iterations and 38.6 s, 37.3 s of it load time against 0.35 s of BSIM4 evaluation. ESpice's `02-baseline.md` records the same unknowns, steps (within one) and iterations per step on the chain decks.

## 2. `gpu`, from its files

- **Logs.** Every figure in the DELTA table is in `raw/*.log` to the stated digit.
- **Ledger.** Function times summed from the logs: 362 s (A100, four calls), 202 s (H100), 290 s (L4); SPEND.md has 370, 207, 295. With cold starts: A100 9.1 of 40 min, H100 4.2 of 20, L4 5.7 of 15. Within the caps. Tier B (ESpice on a card) was not built.
- **Method.** Synchronisation inside every timed region; one warm-up, five repetitions; refactor bit-equal to the host on lanes 0 and W-1 in every row; the corrected read stride revisits no line within a launch, and the rows from the faulty stride are excluded.
- **Stand-ins are named as such.** No ESpice, Gompute or VerA kernel ran, nor the bitwise check of Gompute's unfused PTX.
- **Verdicts the data do not carry.**
  1. "Corrected (x3 to x6)", "the brief's price is three times too low". The stand-in moves 16 to 24 bytes per pair, ESpice's modelled form 8. The measured A100 rates times 8 bytes give 4.2 to 4.8 ps from HBM and 1.7 to 2.0 ps in cache, close to the model's 3.92 and 1.78: its constants are **confirmed**; the 8-byte kernel was not run.
  2. "A level costs 16 to 57 us": this kernel's longest row on one thread.
  3. "Refuted on H100" for exact products: cuBLAS 13.0 to n = 16,000; the published 1.4x was another implementation. "Not reproduced".
  4. "The 120x is an FP64-poor-card figure": no RTX 4060 ran; the L4 gave 50x.
- **Limits.** One run per card; "A100" was a PCIe board for lane sweeps and DGEMM, an SXM4 for bandwidth and solves; "one core" is an unidentified cloud core; factors are three synthetic replicas of at most 38k unknowns and ASIC_100k.

## 3. Citations

| # | Source (lane) | Claim | Verdict |
|---|---|---|---|
| 1 | Google Patents, US 7,555,416 | "Expired - Fee Related"; lapse 2017-06-30; 21 claims | confirmed; the page calls its status an assumption |
| 2 | Google Patents, US 8,437,988 | "Active", adjusted expiration 2031-12-10; fees 2016, 2020, 2024; claim 1 recites a joint solve with the time step unknown | confirmed |
| 3, 4 | US 6,518,742; US 6,577,992 | "Expired - Fee Related" 2019-10-29; "Expired - Lifetime" 2019-05-07 | confirmed |
| 5-7 | Crossref: Pelgrom; Ho, Ruehli, Brennan; 10.1007/s00034-024-02780-5 | pp. 1433-1439; pp. 504-509; a GPU explicit-integration paper | confirmed |
| 8 | GATSPI, arXiv 2203.06117 | kernel 28-1,198x; minimum on a 1.8M-gate design | confirmed |
| 9 | Börner, Güttel, arXiv 2506.11657 | 19 solves against 217 at 81,174 unknowns | confirmed |
| 10 | Liang et al., arXiv 2505.02977v2 | 10 iterations, 68.16 ms against 40, 527.21 ms | confirmed |
| 11 | Basker, arXiv 1601.05725 (`bigdesigns`) | fill 0.6 to 9.9 on 19 of 22 matrices | confirmed (KLU's ordering) |
| 12 | SABLE, arXiv 2606.07099 (`hardware2`) | 5.4 / 22.3 ms; 253.7 / 493.9 ms | confirmed |
| 13 | Liu et al., SC23 | 4.6-6.5x and 3.7-5.2x on A100; no circuit matrix | confirmed; CPU core count not stated |
| 14 | Yamazaki et al., slides | 8.3x, 17.5x, 8.7x | confirmed |
| 15 | Yamazaki et al., paper | 12.4x | present: against `hardware2` |
| 16 | AMD white paper | 460, 614 GB/s; 1.0, 1.6 TB/s | confirmed; theoretical |
| 17 | EEspice, arXiv 2604.03079 | 45x; 29.6 of 47.2 s | 45x confirmed; the rest not on the abstract page |
| 18-20 | arXiv 2101.02270, 2610.27930, 2506.05793 | batch curve; "matches the CPU's throughput"; "latency or bandwidth" | not found on the abstract pages reached |
| 21 | Claus et al., TOMS 2023 (`crossfield2`) | no BLR compression on two circuit matrices; about 2x from lossy compression | confirmed |
| 22, 23 | arXiv 2509.16219; 1407.3023 | 1.95-3.27x; 184 parameters in ten minutes | confirmed |
| 24 | Kim, Jones, Horowitz (abstract) | about 100-1,000x | confirmed |
| 25 | NVIDIA cuBLAS post (`gpu`) | emulation first shipped in CUDA 13.0 Update 2 | confirmed |

Tally: 21 confirmed (one of them against a lane), 1 partly, 3 not found on the page reached. No invented citation.

## 4. Over-reach

**`models`**: one default card per model (L = 100 nm), synthetic bias sets, no foundry card.
1. "Confirmed: ESpice's shares": one card; ESpice's figures taken from the brief. "Consistent with".
2. Width and lead-protocol figures are for a BSIM4 with its nine `ddx` calls zeroed, not the shipped model.
3. "Refuted: untested on 0.17.1": holds for the compiler, build script and four devices on the CPU target only.

**`oracle`**: ngspice, not ESpice; 16 decks from one generator with one BSIM4 card and a 2 ps cap; two corpus decks; a loaded machine.
4. "First iterate 37-50%, not 33-43%": the share is one over the iterations per point, and these capped, mostly idle decks run at 2.0.
5. "Refuted: the LU dominates post-layout": the brief says "with dense fill". The data give a thick and thin split.
6. Logic 10k's 79% is the first 60 ps of 500, under load.

**`bigdesigns`**: counts; synthetic device values (5 to 7 draws); one PDK; one step size above 163k; one right-hand side.
7. "N2: 7-17x" reads as a speed-up beside the win table; it is a multiply-add count.
8. "Restate N2's kill test as gain": N2 fails round 3's 30-iteration line on the two largest designs and under stress. Changing the line is a decision.

**`crossfield2`**
9. "Register Y4": four small linear circuits; no controlled sources; the one real pattern has no index-2 unknown.
10. "Hierarchical formats: dead": two designs of useful size, synthetic values, a flop model.

**`hardware2`**
11. Three 64-core win-table cells rest on "0.55 to 0.75 of a laptop core (unverified)". Argued; "medium" is not earned.

**`dynamics`**: toys (bench MOSFET, 97 to 489 rows); one behavioural PLL.
12. "5.3-10.0x": the upper end is variant D3, which the lane declines as a default. D1 alone: 5.4 to 9.2x.
13. "12.6-16x fewer VCO evaluations than the best transient": the baseline is TR-BDF2, which the same report shows is the dearer transient. Against the trapezoid: 7.8x and 10.4x. No matched-accuracy point exists.
14. "A nonlinear logic front is a multirate workload": one 200-stage chain. D5 "extending registration 8": one behavioural loop.

**`gpu`**: section 2. **`references`**: row 10 only.

## 5. Consistency

- **`oracle` against the brief's split.** Agree: pre-layout is evaluation-bound. ESpice's own baseline already shows thin chain decks are not LU-bound; "at least 50-76%" stands for thick decks.
- **`models` against round 3's P3.** `models` is right for BSIM4 (0.56 to 0.62 in two independent builds); round 3's own second column then gives P3 at 0.81 to 0.93. PSP103 at 0.67 to 0.72 is worse for P3.
- **`bigdesigns` against round 3's table.** Identical on the three shared designs. Above 163k transistors every round-3 range is exceeded, and B1's "about 2x" becomes a failed fill test on six of six.
- **`hardware2` against `gpu`.** The static count's 1.1 ns per BSIM4-class instance on an A100 meets 1.72 ns on the stand-in. "Bytes bind" holds for refactor and solve; the card adds one exception, device evaluation. Both lanes reach 5 to 7 own-factor lanes for the SRAM deck, both from a modelled chain. `hardware2`'s 3 to 8 us level and 50 to 200x thread ratio are replaced by measurements.
- **`crossfield2` against `bigdesigns` on widths.** Three quantities: front order 615 to 3,521; widest maximal supernode of the numeric factor 786 / 428 / 139; widest strict fundamental supernode 59 to 196. Both say the dense work is tall, narrow fronts.
- **Layout.** `gpu` calls ESpice's lane arrays lane-major, `hardware2` interleaved. The measurement stands either way.
- **`dynamics` against ESpice and round 3.** ESpice's rail closure is reproduced; round 3's S1 gains survive nonlinear devices only with an ideal or sub-tolerance rail.

## Changes to the brief, verified

Labels: **MH** measured in round 4 and reproduced here; **MC** measured on a card (logs checked); **P** published, re-opened here; **A** argued.

**2.0 and 2.1**
1. Replace "No GPU was available in any round" with: "Round 4 ran stand-in CUDA kernels on a rented A100, H100 and L4, one run each, against an unidentified cloud core. No ESpice, Gompute or VerA kernel has run on a datacenter card." Add to "what exists": ngspice wall-time splits with BSIM4, VerA built on 0.17.1, real structure to 795k unknowns. [MC; MH]
2. Dagger sentence: "of 46 dagger marks, 39 are confirmed against an index, 1 is corrected (Pelgrom: pp. 1433-1439), 4 rest on a secondary bibliography, 1 on its title, 1 is unreachable; none was read in full." [P; three records re-opened]

**2.2**
3. Pre-layout: "device evaluation is 83-88% of ngspice's transient at 1k and 77-81% at 10k (KLU; generated decks, one BSIM4 card, 2 ps cap)." [MH]
4. Post-layout: "the LU bound holds for thick decks: factor 62% (SRAM 10k), 41-56% at 1k. On thin decks (chain, ring) factor plus solve is 20-23% and ngspice spends 21-29% restamping extracted R and C." [MH; SRAM 10k not rerun]
5. Operating point, add: "ngspice: 26-30% on chain 10k (193 iterations, gmin stepping)". [MH]
6. Bypass row, add: "ngspice's tolerance-keyed BSIM4 bypass skips 15-32% of evaluations and buys 8-15% of pre-layout transient time at 0-15% more iterations." [MH]
7. TR-BDF2 row, add: "ngspice's trapezoid and Gear both take 584 points and 1,168 iterations; trapezoid error 1.94 mV (0.157 mV at 1e-6). TR-BDF2's 165 steps came with 3.8 mV (ESpice-measured): matched accuracy is open." [MH]
8. Block low-rank row, add: "on two real factors a whole-factor model gives 0.60 / 0.74 of dense flops at 1e-4 and 0.90 / 0.96 at 1e-8." [MH ranks, A model]
9. Stale-LU GMRES: "its reopen bar is met: a factor costs 93 to 555 solves on six real designs above 70k unknowns." [MH, counts]

**2.4**
10. "The shipped `bsim4va` and `psp103` do not declare `batch_ok`; `ddx()` is the blocker." [MH for the flag; the trace is the lane's]
11. Lead protocol, add: "on a `ddx`-free BSIM4 variant: 2.7-3.7 runs per batch unsorted, 1.00-1.10 sorted at width 4, 1.01-1.23 at width 8; 1.9-2.7x per point sorted, 0.3-0.9x unsorted." [MH]
12. Add: "values-only over dual evaluation by CPU time: 0.56-0.62 (BSIM4), 0.67-0.72 (PSP103). `eval` plus `q` costs 1.64-1.72 (BSIM4) and 1.89-1.96 (PSP103) times one `evalQ`. BSIM4's ten path latches reach only charge values." [MH; one default card each]

**2.5**
13. H1: "1/64" becomes "1/61 on the RTX 4060 (ESpice-measured); 1/49 measured on an L4". [MC]
14. H2 rule, last sentence: "On an A100 and an H100 a saturated batched refactor and a 16,384-right-hand-side solve use 2-4% of the FP64 rate; device evaluation (a BSIM4-sized stand-in) is arithmetic-bound. Free lanes = single-call time / (F x price per pair-lane); the price is bytes per pair over the stream rate (table 2.6). ESpice's single-call time on a card is unknown." [MC]
15. Win table, post-layout single, H0 and H1: "Nested-dissection direct (0.38-0.55 of AMD's flops on six designs of 73k-795k unknowns); high. One candidate, N2: 6.8-17.5x on three logic designs, 2.9-12.8x on two memory arrays, 1.6-2.1x with half the gates switching; 17-42 iterations, 49-81 under stress; multiply-add counts, synthetic device values; low to medium." Remove B1. [MH]
16. Post-layout single, H2, add: "one right-hand side is 9-30x slower on a card than on one core with a row schedule, 2.2-8.9x with inverted supernode blocks; the card passes one core at 4-64 right-hand sides." [MC, four factors]
17. Cold operating point, add: "ngspice with BSIM4: 31, 82, 291-390, 454-552 iterations at 50, 200, 1,000, 10,000 stages; 1,511 at 200 stages with a mid-rail input." [MH]
18. Widely separated time scales, H0: "Incumbent. S1 with a stamp-based ledger (D1) saves 5.4-9.2x unknown-solves on three toys with an ideal rail, 0.5-2.5x in device evaluations once a resistive rail is shared, and misses its error bound on a sample-and-hold (4.2-5.2x)." [MH, toys]
19. Mixed-signal, add: "on one behavioural PLL TR-BDF2 needs 1.6x the trapezoid's Newton iterations, and plain transient miscounts cycle slips at reltol 1e-3." [MH, toy]
20. Ensemble moments, add: "590x at 400 mismatch parameters on one 120-unknown cascade (DC)." [MH, toy]
21. Registered 1: "0.38-0.55 on six designs above 70k unknowns". Registered 5: "N2 only". Registered 6, add: "on BSIM4 a whole-`Instance` key fails in transient (65-86% of equal-voltage pairs differ after two commits); key on the model row, the unknowns read and the held values; re-reading the per-instance charges costs 0.54-0.57 of a dual `evalQ`." [MH]
22. Real-structure table: "73k-795k unknowns, six designs: work 813-15,157 x nnz(A); depth 1,103-6,852 columns, 120-1,209 fundamental supernodes; widest front 615-3,521 with 67-98% of flops in columns at least 256 wide; B1 fails its fill test on all six." [MH]
23. Bullets: "wire-interior pivots hold 59-82%". "N3: 28-62x on two designs of ten; above 40 iterations or no convergence in 26 of 28 draws on the memory arrays and the designs above 500k unknowns; with a lognormal spread on gm its largest block grows from 92 to 4,395 unknowns." "3-18x against SPICE3-class baselines without factor replay." [MH; the last A]
24. Power grids, add: "two real SRAM grids are thin at DC (F/n 12 and 53) and 42x and 337x dearer to factor with their coupling capacitors. The 76k grid: condition 1.2e9 raw, 1.8e6 Jacobi-scaled; an f32 factor needs 3-4 refinement steps; the best of five multigrid set-ups costs 225 direct solves." [MH; the 4.9M grid not rerun]
25. Depth, add: "amalgamated pivot blocks of at most 64 columns leave 25-126 levels at +20-46% entries; at most 256, 15-36 at +34-69% (counts, six designs). On a card, inverted supernode blocks cut one-right-hand-side solve time 2.2-8.8x on four factors." [MH; MC]
26. Precision 2: attribute "1.4x on Hopper" to the Ozaki-II papers (round 2) and add the measured ratios of table 2.6 (on an L4: 1.4x, 3.9x, 4.9x at n of 1,000, 2,000, 4,000). Precision 3: "fronts are 615-3,521 in order, but pivot blocks are at most 786 wide and those at least 128 wide hold under 5% of the flops on two designs; the work is rank-k updates with k of 24-741, a shape not measured". B3 is an H1 hook only. [MC; MH]
27. P3: "0.81-0.93 of predictor-Newton at the measured ratio". [MH ratio; toy counts from round 3]
28. Hooks, add: G1 (width cap for amalgamated blocks), G2 (N3 with in-block capacitance), G3 (growth-rate probe), Y5c (device-free symmetric preconditioner), Y1b, Y2c, Y3b, Y3c, Y4 (build-time index check), D1, D2, D5 (phase events), K4 (kernel census from `ptxas`). Replace S1's linear-toy figures with item 18.
29. Dead, add: B1 on extracted designs; hierarchical direct factors on real fronts (two designs); reduced bases across mismatch (one circuit); one-pass IMEX and fixed two-pass splitting on real structure; DMD starts for driven shooting; LTE-only multirate on nonlinear toys (3.98x, 48.6x error); exact products on A100 and H100; lane-major values in a batched refactor on a card (8-10x at saturation on an A100); lane width 8 as a default.
30. Prior art: "Google Patents displayed, on 2026-12-19, US 7,555,416 as 'Expired - Fee Related' (lapse dated 2017-06-30) and US 8,437,988 as 'Active' (adjusted expiration 2031-12-10, three fees recorded); the page calls its status an assumption." Reword 8,437,988 to "event detection followed by a joint solve for the state and the crossing time". Add US 6,518,742 (near S4) and US 6,577,992 (near P2), both displayed as expired. [P]

**2.6**: replace the table. [MC unless marked]

| Claim | A100 / H100 / L4 | Status |
|---|---|---|
| FP64:FP32 | 1:1.99 / 1:1.83 / 1:49 | measured; RTX 4060 not run |
| Launch; with spinning sync; with blocking sync | 1.9-3.6; 7.1-8.0; 31-85 us | measured |
| Bus, pinned | 26 / 54-55 / 12-13 GB/s | measured |
| Stream copy; copy inside L2 | 1.66; 4.1-4.6 / 2.96; 6.4-7.4 / 0.24; 2.2 TB/s | measured; the 4.5 TB/s estimate holds |
| Pair-lane price, 24-byte kernel | 11.3-12.3 / 5.9-6.7 / 69-76 ps | measured; the 8-byte form not run |
| Thread against one cloud core | LU replay chain 116-171x; device stand-in 22x / 13x / 50x | measured |
| Device break-even, one core | 29-44 / 19-31 / 90-111 instances | stand-in |
| Shared-factor solve, 16,384 right-hand sides | rows 1.6-1.8e11 / 2.3-2.9e11 pairs/s; panels or inverted blocks 3.3-4.3e11 / 5.0-6.9e11 | measured; never FP64-bound |
| Exact products over native DGEMM | 0.04-0.39 / 0.07-0.35 / 1.4-4.9 | measured, cuBLAS 13.0 |
| Unfused multiply and add; f64 divide as 8 FP64 slots | at the assembler | MH; not checked on a card |
| LU floor, chain step, evaluation plus LU, 8,192-point lanes, first JIT, HIP, ESpice's free lanes | | not run |

**3 and 4**
31. 3, item 2: "width 8 over 4 is 1.24x on arithmetic, 1.04x on an `exp` body and 0.81-0.91x on a body with scalar `log1p`". [MH]
32. 3, item 5, replace the untested list: "VerA's build script and compiler build unchanged on 0.17.1, and `bsim4va`, `psp103`, `mos1` and the diode compile against the contract for the CPU; seven of VerA's test steps pass (lane; not rerun). Untested: GPU emission of a production model, VerA's other test steps, ESpice's build script and the rest of ESpice." [MH]
33. 4.2: "every value array a batched kernel walks stores the lanes of one nonzero adjacently". [MC]
34. 4.4, requests to VerA, add: a latch-free charge output (the value before the latch, plus its constant); `ddx` as a per-point family primitive, so `bsim4va` and `psp103` can declare `batch_ok`; the region signature taken from the batched call (a separate call costs 0.82-0.94 of a values-only `evalQ`). [MH for the costs; neither request is built]
35. 4.6: "nodeset handling costs O(nodesets): ngspice spends 37 of 39 s of one operating point there". [MH] "Solve form is also chosen by right-hand-side count." [MC, stand-in]
36. 4.9 machine file: per card add stream rate, in-cache rate and pair-lane price; replace any free-lane field with the rule of item 14; price f64 divide and square root as 8 multiplies on H1. [MC; MH]
37. 4.10: "`r4/oracle/fixtures.json` holds ngspice 45.2 fixtures for three decks. At defaults ngspice is within 1-3 mV on them only because the decks cap the step at 2 ps (105 mV without); the 1e-6 option set aborts on the post-layout SRAM." [MH]

**6**
38. New decisions: oracle policy (a tolerance per fixture, or analytic and converged references only); a new bench BSIM4 card before ranking bypass or multirate; N2's kill line (30 iterations, or a gain in time); P2's charges (re-read, or shared as a rounding change); the f32 guard (scaled condition number or first-solve error); a stamp-class declaration for Y4; B5's fallback when the check at a located event fails; inverted blocks as the default card solve; L4-class cards as an H1 target; a server reference host; an absolute floor for multirate classification.

### Do not adopt

1. `models`: PSP103 "0.54-0.65", "2.05-2.08", "1.45-1.48 us". Not reproduced.
2. `bigdesigns`: "a 1% spread gives 4,395" (no log); "seven designs" (six); "N2 7-17x" as a speed-up (counts); "budget 2 x 45 Krylov vectors" (argued).
3. `oracle`: "the first iterate is 37-50%, not 33-43%"; "refuted: the LU dominates post-layout" (section 4, items 4 and 5).
4. `crossfield2`: "register Y4" (toy evidence, no controlled sources).
5. `hardware2`: the three 64-core win-table cells and "split H0" (no server measured); "refuted: 12.4x" (it is in the paper).
6. `gpu`: "the brief's price is three times too low" and "refuted: 1.78-3.92 ps" (another kernel; the constants are confirmed); "a level costs 16-57 us", knees of "120-480 lanes" and U3's thresholds as card properties (they are the stand-in's); "refuted: 1.4x on Hopper" (not reproduced); "120x is an H1 figure" (not measured).
7. `dynamics`: "5-10x" for S1 and "12.6-16x fewer evaluations than the best transient" (use 5.4-9.2x and 7.8-10.4x, marked "toy"); S4 "with D5" as a registration.
8. `references`: "the quadratic is in dependent claims".

### Still unknown

ESpice, Gompute's emitted PTX and the real BSIM4 kernel on a datacenter card (`gpu2` is trying; not audited); an RTX 4060-class card; the 8-byte refactor form; production-model Jacobians on an extracted design, hence every N2 and N3 iteration count; any wall time for a torn-Krylov solve; emulated rank-k updates; a server host; foundry cards and real bias for VerA timing; logic 10k beyond its first 60 ps; numerics on the 4.9M-node grid; S1 with production models and extracted rails; the PLL at matched accuracy; the dependent claims of US 7,555,416 and all claims of US 6,577,992 and 6,518,742. No legal conclusion is drawn above.
