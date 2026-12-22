# Round 3 audit

Auditor: independent agent, 19 December 2026. Scope: the nine round-3 lanes under `round3/`. Nothing new is proposed here.

How the reruns were done. Every agent script was copied byte for byte (checksums in `logs/sha_orig.txt` and `logs/sha_copy.txt` agree) into `audit/rerun/<lane>/` and run there with `python3 -I -B`, one at a time, so that no agent file was overwritten (the `netlists` scripts write `out_*.json` and `cache_*.pkl` beside themselves). The three real designs were rebuilt from the SPEF, DEF and cell files, not loaded from the agents' pickles. Zig work used copies under `audit/tc/` with its own cache directories. No agent file is newer than the start of the audit. Logs: `audit/logs/`. Drivers: `run_all.sh`, `run_rest.sh`, `run_extra.sh`, `run_zig.sh`. Two scripts are mine: `xcheck_depth.py`, `fn_coverage.py`.

Not rerun: the long Gompute test builds (logs read instead, as instructed); `literature/bibgrep.py` (a grep helper); `netlists` on the 1k replica decks, the small SuiteSparse matrices, the 1 ps and 1 ns points of RAM128, and seeds other than 0 and 1; the disassembly counts in `toolchain/spike_017.dis`.

---

## 1. Rerun

### 1.1 Result per lane

| Lane | Scripts rerun | Verdict |
|---|---|---|
| `hardware` | `h1_model_sensitivity.py` with ESpice's two data files | Output is identical to `h1_output.txt` (`diff` empty). Every number quoted in REPORT and DELTA is in it |
| `timescales` | all five scripts, 21 invocations | Reproduces. Three cosmetic mismatches (below) |
| `formulations` | all six scripts, 14 invocations | Reproduces. Two small mismatches (below) |
| `crossfield` | all six scripts | Reproduces. One non-deterministic count (below) |
| `literature` | `exp1_f32_mesh_precond.py` | Reproduces. One wording mismatch (below) |
| `netlists` | calibration, three replica suites, three real designs rebuilt from source data, sweeps, depths, block levels, ASIC_100k, three power grids, one seed variant, one stress variant | Headline counts reproduce exactly. The stress numbers do not (below) |
| `prelayout` | all seven scripts, 26 invocations | Reproduces, except the chain's bit-equal duplicate figures (below). This is the one mismatch that changes a claim |
| `toolchain` | Zig version; registry demonstration rebuilt (four variants); spike rebuilt and run; back-port probe repeated on copies (12 test roots); logs read | Reproduces. One quoted message is in no log (below) |
| `sources` | no scripts | Section 2(d) |

### 1.2 Mismatches (stated value against observed value)

| # | Lane, place | Stated | Observed | Weight |
|---|---|---|---|---|
| 1 | `prelayout` REPORT 1.2 first table, chain, "device duplicates, exact bits"; DELTA "96.6% (chain)" | 0.966 | **0.8935**, twice (`pl_dedup_chain_stats.log`, `..._again.log`) | changes a claim |
| 2 | `prelayout` REPORT 1.2 second table, chain, "P2 dedup, exact bits"; candidate P2 "6x (chain)" | 0.169, so 6x | **0.472, so 2.1x** (`pl_dedup_chain_acc.log`) | changes a claim |
| 3 | `prelayout` REPORT 1.2, chain error | 3.54e-2 V | 3.71e-2 V | small |
| 4 | `prelayout` section 2 ranges | linear predictor 0.74 to 0.87; P3 0.43 to 0.61 and 0.51 to 0.72; against predictor-Newton 0.69 to 0.79; one-iterate accept 0.63 to 0.79; chord family from 0.36 | 0.74 to 0.86; 0.44 to 0.61 and 0.52 to 0.72; 0.68 to 0.80; 0.63 to 0.76; from 0.35 | rounding |
| 5 | `prelayout` Experiments, kernel timing | 105 ns against 169 ns | 52 ns against 84 ns (ratio 0.62 both times) | load only |
| 6 | `netlists` REPORT 5, RAM128 stress | B1 27 / 36 iterations, 1.3x; N2 59 iterations, 1.2x | with `F_SW=0.5`, seed 0: B1 24 / 32, 1.4x; N2 38 / 48, 1.6x; N3 no convergence in 999, nor in 600 restarted (that part agrees). The report does not give the setting it used | moderate |
| 7 | `netlists` REPORT 6, aes grid | 76 PCG iterations, 413x | 75 and 74; 408x and 402x (`aes_reg_grid`) | small |
| 8 | `netlists` REPORT 6 | "aes" and "jpeg" without saying which file | aes matches `aes_reg_grid` (n = 108,496); jpeg matches `jpeg_irreg_grid` (n = 280,315, F/n 739 / 392, 225x). `jpeg_reg_grid` gives n = 257,818, F/n 200 / 125, 377 to 382x | labelling |
| 9 | `netlists` Experiments, `spef_build.py <name> <spef> <def> <cells>` | argument called `<cells>` | the argument must be the library root (`ext/sc_hd`). Given `ext/sc_hd/cells` the script skips every cell without failing and reports a transistor-free matrix (digital_pll n = 2,265, kill ratio 0.955) | reproducibility trap |
| 10 | `crossfield` REPORT X10 table and Experiments | rounding-class row 30 adds, weighted 109, 61 operations, ratio 1.57 | 29, 108, 60, 1.56. Greedy extraction depends on hash order | small |
| 11 | `literature` Experiments | "kappa = 7.6e2, 2 iterations in every variant" | 2 / 3 / 2 (the shifted factor takes 3) | small |
| 12 | `formulations` REPORT 3.2, entries per row of the local inverse | 13 / 39 / 78 / 130 | 13 / 38 / 76 / 125 at 40x40 | small |
| 13 | `formulations` REPORT F4 | "10 to 15 at 10x, 22 to 36 at 100x" | holds for 0.1 nH (10 / 15, 22 / 36). For 1 nH: 8 / 14 and 11 / 36 | small |
| 14 | `timescales` REPORT 1, travelling front | multirate 0.26 to 1.53x; `audit+apply` 0.26 to 0.31x | at cap 1024: 0.28 to 1.53x; `audit+apply` 0.28 (TR-BDF2) and 0.49 (trapezoid). The cap behind the stated figures is not given | small |
| 15 | `timescales` REPORT 3.4 | 147 lanes | script prints 148 | cosmetic |
| 16 | `toolchain` REPORT 2d | two compile errors quoted "verbatim" | `bad_launch.log` and my rebuild contain only the first (`f32` column). "missing tuple field with index 6" is in no log | unsupported quote |
| 17 | `toolchain` REPORT 1 | failure quoted as `log10f` 2.000 ulp | the same test output also lists f64 `log10` at 2.000 ulp against the host libm. The count 75 of 83 passed, 7 skipped, 1 failed is right on 0.17.1 and on 0.17.0 | omission |
| 18 | `toolchain` REPORT 5 timings | e.g. scalar diode 5.134 ns | 5.359 ns; all rows within 7%; every bit-identity check true | noise |

Everything else checked equals the reports to the printed digit. In particular: the calibration against ESpice (n within 1, F ratio 0.97 to 1.18); housekeeping, RAM128 and digital_pll rebuilt from raw data (n, transistor counts, F, F/n, depths, widest fronts, kill ratios 0.478 / 0.350 / 0.239, iteration counts, N2 and N3 gains); ASIC_100k; the PNOISE figure by three routes; all multirate, envelope, periodic and mixed-signal tables; all depth tables of `formulations` and `crossfield`; the Sobol and surrogate tables; the operating-point table.

### 1.3 `toolchain` log and rebuild checks

- Zig used: `toolchain/zig017/ziglang/zig version` prints `0.17.1`; `zig0170` prints `0.17.0`.
- `gompute-test-0171.log` and `gompute-test-0170.log`: both end `20/22 steps succeeded (1 failed); 75/83 tests passed (7 skipped, 1 failed)`. `gompute-main-test-0171.log`: `38/42 steps succeeded (2 failed); 56/63 tests passed (7 skipped)`, with a SEGV and `v_permlanex16_b32`. As reported.
- Registry demonstration, rebuilt on 0.17.1: three analyses run; the file without `run` fails with the reported message; a fourth conforming file is picked up; with the `dependOnDirectoryContents` line removed the fourth file is silently ignored. The trap is real.
- Spike rebuilt in 21.6 s, run in 3.7 s. The emitted PTX is byte-identical (comments aside) to `spike_kernels_sm89.ptx`: 1,229 lines, 7 entries, no `fma`, one 200-byte parameter for `raw_mos_block`.
- Back-port probe: section 2(e).

---

## 2. Contradictions

### (a) Post-layout depth: F1, X1, L1 and the real matrices

They are one idea in three unit systems, and one of the three is a different published technique.

| Source | What is counted | Matrices | Figure |
|---|---|---|---|
| `formulations` F1 | dependent products for **both** triangles, two products per supernodal level: 2(2h - 1) | synthetic rails 40x40, 70x70 | 582 / 1,034 column levels to 106 / 130 with no fill, 70 / 94 with bottom subtrees of 32 (+24% / +20% entries) |
| `crossfield` X1 | supernodal levels of **one** triangle, one step per level | the same two matrices | 291 / 517 columns to 27 / 33; 18 / 21 with relaxed chains (+19% / +17%) |
| `literature` L1 | number of no-fill inverse factors per triangle against elimination-tree height | 11 structural test matrices under minimum degree (published 1992) | 10 to 40 against about 130 to 550, a factor of 16 on average |
| `netlists` | elimination-tree height in columns, and in fundamental supernodes | three real sky130 designs, ASIC_100k | 1,103 / 2,974 / 1,085 columns; 120 / 408 / 144 supernodes |

- F1 and X1 are the same technique (inverted supernode pivot blocks) measured on the same matrices: both find supernodal heights 27 and 33. X1's ratio (11 to 25x) is about twice F1's (5.5 to 11x) only because X1 counts a level as one step and one triangle, while F1 counts the block product and the update product. F1's unit is the one that matches "dependent kernel steps". X1's "B1 chain 320 / 352" is 700 / 787 in F1's unit, and it leaves out the cell-block refactor chain.
- L1 is the partitioned inverse, a different factorisation of the inverse. Its "16x" is published for symmetric positive definite structural matrices under minimum degree and was not measured on any circuit matrix. `formulations` argues it collapses to F1 on these graphs. Treat L1 as prior art for the same slot (a factor with a product solve form), not as a third gain.
- Unit check done here (`xcheck_depth.py`): `netlists`' counting on the synthetic rails gives 291 columns and 28 supernodes (40x40), 517 and 34 (70x70). So `netlists`' units are F1's and X1's units to within one.
- What survives on the real matrices: under nested dissection the supernodal height is 120 (RAM128), 408 (housekeeping), 144 (ASIC_100k), not 27 to 33. Counting levels, the solve chain is 9.2x, 7.3x and 7.5x shorter than the column chain. Counting dependent products for both triangles it is about 480, 1,630 and 570 products against 2,206, 5,948 and 2,170 column levels: 4.6x, 3.6x, 3.8x. Amalgamated or relaxed supernodes were not measured on real structure. Nested dissection does not always shorten the supernode chain (replicas: 50 against 40, 115 against 58).
- The refactor chain is untouched by all three. F2 and X2 (Newton-Schulz fronts) were tested on one root front with exact children.
- The published GPU figure `crossfield` attaches to X1 (12.4x over cuSPARSE on a V100) belongs, in the paper, to its partitioned-inverse variant; the same paper also has an option to invert diagonal blocks. The baseline is cuSPARSE.

**Brief should say.** "Solve depth can be counted in supernodal levels instead of columns (inverted pivot blocks; rounding class). On three real matrices of 100k to 150k unknowns that is 7 to 9 times fewer levels, 120 to 408 levels per triangle remaining (counts). The synthetic family understated real depth by 4 to 12 times. Refactor depth is still open."

### (b) B1 on real designs, and the work built on B1

`netlists` is right on the evidence, and its numbers reproduce from raw data.

- B1's fill test fails on housekeeping (0.478) and RAM128 (0.350), passes on digital_pll (0.239). Iterations to 1e-10: 12, 18, 8. Gain over nested-dissection direct with orthogonalisation: 2.0x, 1.9x, 2.3x. On ESpice's own generator: 5.0 to 6.7x (logic), 1.6 to 1.9x (sram), 0.6x (chain).
- The cause is structural and therefore robust: with the mesh removed the remainder still has F/n of 2,469 and 41,891; non-mesh pivots hold 69% and 81% of the flops.
- Limits of that evidence: device values are synthetic, so iteration counts are soft (the stress run moves them); three designs from one PDK and one flow, 163k transistors at most; supply geometry partly synthesised (sheet resistance from memory, via and pad values assumed); counts, not times.
- `formulations` (F1 inside B1, F3) and `crossfield` (X1 inside B1, X3) measured on the synthetic family, where the cells are exact 5x5 diagonal blocks and the cell block's chain is 56 to 79 columns. Their B1-relative figures (460 / 547 steps, 258 / 313, 290 / 275, 637 to 1,032) do not transfer: on real designs the cell block itself is thick.
- N2 reproduces at 3.1x, 4.0x, 7.1x on the three designs at 10 ps. It is state-sensitive (stress: 1.2 to 1.6x) and step-sensitive (RAM128 1.7x at 1 ps by the report).
- N3 reproduces at 62x and 51x on housekeeping (58x with seed 1), 1.1x on RAM128, no convergence under stress, 1.1 to 5.9x on digital_pll, 4.8 to 5.2x on the logic replica. Its large gain exists on one design.

**The post-layout row should say.** H0 and H1: "Nested-dissection direct is the reference (0.49 to 0.68 of AMD's flops on thick real matrices). Torn Krylov is a candidate family under kill tests: B1 about 2x, N2 3 to 7x, N3 37 to 67x on one logic design and a failure on a memory array. Counts on real structure with synthetic device values; tolerance class." H2: "Direct on the card; ESpice's model gives 1.5 to 4.5x for evaluation plus today's AMD-ordered device LU against 8 laptop cores; nested dissection on a card is unmodelled." B1 is no longer a winner on any class.

### (c) `hardware` against round 2

Arithmetic checked by rerun (identical output) and by hand.

- **55 to 263 lanes.** ESpice's own M4 row (`10-device-lu-chain.md:412`) gives W = t_step x 2.425e12 / (F/S_r) = 55 and 263, and then says throughput ends at the L2 at 1.78 ps per pair, 4.3 times under the pipe. So the brief quoted the pipe count as a free-lane count. Confirmed. The replacement figures (9 to 13 and 43 to 61 by L2; 4 to 6 and 20 to 28 by HBM; values leave a 40 MB L2 at 2 and 5 lanes) follow from 8 bytes per pair and the datasheet rates. They are argued, and they rest on an L2 rate nobody has measured.
- **Shared factor "FP64-bound at W of 5".** Round 2 counted only the L value. A multi-right-hand-side solve also loads one per-lane value per pair, so it stays at 2/(8 + 8/W), at most 0.25 flop per byte, against balance points of 1.08 (L2 estimate) and 2.38 (HBM) on an A100. Correct. It crosses the L2 point with panels of 9 to 16 columns and the HBM point only near 32.
- **B6.** With memory-bound lanes a batched complex call costs 8.9 to 19.7 single calls, giving 1.3 to 2.7x and 5.8 to 12x (linear), 0.8 to 1.6x and 3.6 to 7.4x (mild), against 11.9, 57, 7.3 and 35.1. Arithmetic correct. Both sides are models.
- **H100 scaling.** 34 / 9.7 = 3.5 in FP64; 3.35 / 2.039 = 1.64 in bandwidth. Correct.
- One convention to state in the brief: these "balance points" use 2.425e12 pairs per second for an A100 (ESpice's figure: unfused multiply and subtract, so a quarter of 9.7 TFLOPS). `formulations` 3.4 uses 4.86e12 for the same card. The two agents differ by 2; nothing important depends on it.
- `crossfield` X6 still leans on "55 to 263 free lanes". Its 4 to 5 complex lanes (8 to 10 real-equivalent) fit the memory-bound count on the sram deck and are marginal on the logic deck.

Evidence favours `hardware` on all four. They are refutations of a model by better arithmetic, not by measurement. B6 becomes a hook.

A separate conflict: "flat past 8 threads". The brief quotes `per-step-speed.md:281` ("capped at 8 lanes and measured flat beyond"). `exec_config.zig:110-111` says "measured flat or worse past 8 on a hybrid CPU". `04-levers-cpu.md` C6 says "Nothing past 8 lanes was measured: the cap is a constant". `sources` marks the brief correct; `hardware` says it was never measured. Both quote ESpice faithfully; ESpice disagrees with itself. **Brief should say:** "flat or worse past 8 lanes on the 8 P-core plus 16 E-core laptop by a code comment; not measured under the current engine; no data for many-core hosts."

### (d) `sources` corrections against the cited files

| Row | Correction | Checked against | Verdict |
|---|---|---|---|
| 1, 3 | `main` is 132,426 lines in 385 files; `development` 206,185 in 634; `sparse_lu.zig` 901 against 490; different frontend | `wc` on both trees; directory listings | confirmed |
| 13 | bar is n >= 10,000 and (F >= 50M or (F/n >= 500 and F >= 5M)); source constants | `08-placement.md:69` | confirmed |
| 15 | host LU "at least" 73%, 76%, 50% | `per-step-speed.md:300-302` | confirmed |
| 21 | block low-rank: flops 0.13 to 0.20, bytes 0.19 to 0.26; 3D 0.47 bytes, 0.68 flops | `blr-circuit-matrices.md:40-52, 68-74` | confirmed |
| 24 | "2g + 4" and the two-device LU are in `TODO.md` (393, 534), not in 07; 07's bar is "more than about 10 solves" | `TODO.md`, `07-prior-work.md:20` | confirmed |
| 25 | "unsound" is the perstep one-solve tier; C3 is separate and open | `TODO.md:437-464`, `13-implementation.md:51` | confirmed |
| 30 | `info`, `DeviceInfo`, `deviceCount` are in abd75e4's source; its docs name only `fp64Ratio()` | `gompute-017/src/runtime/compute.zig:21-28, 122`; `REFERENCE.md`, `OVERHEAD.md` | confirmed |
| 31 | raw launch takes an untyped argument array | `gompute-017/docs/advanced.md:134-144` | confirmed |
| 40 | `validate` returns at once unless `validating`; the version check always runs | `vera/lib/contract/validate.zig:226-228`; `contract.zig:200-208` | confirmed |
| 41 | `batch_lead`, `batch_inst` exist; other pins drop `batch_ok` | `vera/docs/host/batching.md:19-27` | confirmed |
| 43, 55 | an event engine runs inside the device; the D2A bridge is a `transition` stamp in `eval` | `vera/lib/sim/rt/device.zig:1-16` | confirmed |
| 46 | "1.5 to 4.5x" is device evaluation plus the device LU of the recorded trace, not nested dissection | `08-placement.md:144`; `05-levers-gpu.md:141-152` | confirmed |
| 47 | "1.4 times its floor" is the evaluation phase of the thick-factor budget | `09-after-the-levers.md:396-399` | confirmed |
| 50 | on 0.18 the vectorizer does not widen a call into `g.math` | Gompute main `SKILL.md:139-141` | confirmed |
| 59 | raw FLOP rates are left out of the price on purpose | `08-placement.md:327-334` | confirmed |
| 60 | 13 decks; ties inside the margin pass; a `known` deck must miss; no post-layout, LU, lane or tiny deck | `08-placement.md:76-86` | confirmed |
| add. | f32 factor with an f64 residual closed; its guard "is an accuracy number of the simulator's own" | `14-precision.md:68-72`; `11-lever-gate.md:110-116` | confirmed |

Not checked: row 49 (a not-found statement), the VerA branch table, the counters of 2.6.

One `sources` line is wrong against another lane: its porting map says "Back-port `@Int`". `@Int` is in 0.17.1's builtin table and `lanes.zig` compiles unchanged there (reproduced). `toolchain` is right; delete the back-port note from the brief.

### (e) "287 unchanged files compile on Zig 0.17.1 with zero errors"

What was compiled, as reproduced here on copies that `diff -r` shows identical to the source trees (one added file, `ref_all.zig`):

- `zig test --test-no-exec` on 12 roots: ESpice `sparse_lu.zig`, `lu_replay.zig`, `lanes.zig`, `core/root.zig`, a `refAllDecls` root over ten solver files; VerA `contract.zig`, `base`, `diag`, `kernels`, `frontend`, `sim`, `osdi_dyn`. All exit 0 with empty stderr. Counts: 33 ESpice files (9,981 lines) and 254 VerA files (95,588 lines). The claim is true as stated.
- What "compiled" means. Every file was parsed and lowered (syntax, unused names, shadowing). Semantic analysis is lazy: it covered the test blocks, what they reach, and for the ten ESpice solver files their public declarations. The linked binaries hold every test block (for example 411 test symbols against 396 test declarations in `lib/sim`). By matching function names to symbols (`fn_coverage.py`, a rough measure: comptime-only and inlined functions leave no symbol, common names can collide), about 72% of named functions have code in a test binary: `sim` 87%, `frontend` 81%, ESpice `core` 92%, solver 81%, but `contract` 36%, `kernels` 41%, `diag` 18%. The contract and kernel modules, the ones a generated device imports, are the least exercised, largely because they are generic.
- What was not compiled: the VerA compiler (`src/`); any VerA-generated device; 352 of ESpice main's 385 files (92.5% of its lines); both `build.zig` files, which would also meet the declared minimum version and the 0.17 build API changes; ESpice's Gompute pin, which is a 0.18-only commit. No test was executed.

Strength: high for "these library files parse and their tested paths type-check on 0.17.1"; medium for "the VerA runtime library ports by copying"; low for the DELTA's rewording of decision 1 ("0.17.1 costs almost nothing in compilation") and for "refuted" applied to the brief's item 4 as a whole. **Brief should say:** "ESpice's solver core and VerA's `lib/` (287 files) compile unchanged on 0.17.1 as far as their tests reach; tests not run; generic code is checked only for the instantiations the tests make; the VerA compiler, generated devices, both build scripts and the rest of ESpice are untested."

### (f) The owner's ruling against "an accuracy number of the simulator's own"

The ruling (`11-lever-gate.md:110-113`): accuracy is SPICE's own option set; a lever that is safe only under a new accuracy number does not ship.

- **P3** uses only `reltol` and `vntol`, so it respects the ruling in form. In substance it is ESpice's C2 (a confirming solve on the held factor, stage 2 a values-only evaluation), which the owner rejected. ESpice measured that the unbounded form fails its corpus: clean only with a bound at 1e-6 of the Newton tolerance, because an operating point 1.6e-6 of tolerance away became 60 times the current tolerance at the first transient point (`04-levers-cpu.md:122-137`). P3's answer is a structural guard (full rule after the operating point and after breakpoints), tested on four toy circuits. It needs a decision, and `prelayout` says so. Its DELTA nevertheless enters P3 in the win table.
- **B1, N2, N3** carry a linear-residual tolerance (1e-6 or 1e-10 here), an iteration cap, restart and fallback rules. The brief's sentence "no accuracy number is introduced" is not ESpice's reading: `14-precision.md:68-72` calls the guard of an f32 factor exactly such a number. They need the decision, or a stop test derived from `abstol` and `reltol`.
- **B4** needs an error target and a level-truncation rule that SPICE's option set does not contain. It needs the decision.
- Also affected: L2's shift and condition test, F2's and X2's residual certificates, P1's and P2's tolerance keys.

No lane settles this. It is the first open decision.

### (g) The ensemble estimators

They are compatible because they are claims about three different quantities.

| Claim | Quantity | Conditions |
|---|---|---|
| Round 2, B4 "1.68x above the floor" | cost times variance of the **mean**, against one pass per sample **with the linear adjoint control variate and iid samples** (1.765e-5 against 1.049e-5; reproduced) | 4-unknown circuit, DC, 6 parameters |
| `crossfield` X4, "15 to 53x" | variance of B4's level-1 mean at fixed N, scrambled Sobol against iid | same toy; 24.8x when embedded in 96 dimensions at N = 1,024; 3 to 5.5x on a 2-sigma indicator |
| `crossfield` X5, "25x lower floor", "45 to 1,448x under B4" | variance left by a better control variate | same toy; pilot of 56 to 500 lanes; pays only below a target error of 96 to 284 uV at sigma 51.7 mV; the limit of about 30 parameters is argued |
| `literature`, "1e3 to 7e7x" | runs needed for a **tail probability** of 8e-5 to 1.2e-9 at 10% relative accuracy, against the **theoretical** plain Monte Carlo count | published, 28 to 2,096 variables |

- X4 and X5 do not contradict "1.68x": they change the sampling and the control variate, which that floor held fixed. The brief's sentence reads as an optimum and must be qualified.
- The published Sobol result (1.9 to 51x at 31 to 403 variables) ordered dimensions by sensitivity and found that scrambling slowed convergence. X4's default is scrambled. Scrambling is what gives the error bar, so keep it, but the published gain is for the ordered, unscrambled set.
- `literature` sets its tail figures against "about 120x at 3 sigma". The comparison mixes sigma levels: the same paper reports 3.2x at a probability of 1.3e-3 (116 variables), which is the 3-sigma case, and reports non-convergence near 1e5 variables.

**Brief should say.** Split the row into moments and tails. Moments: B4, "1.68x above the floor for iid sampling with the linear control variate"; point sets and surrogate control variates as estimator options with toy evidence. Tails: importance sampling as a plug-in, published gains of 1e3 and more only below about 1e-4.

### Other contradictions found

- **Mesh factor refresh.** `netlists`: drop the ladder and refactor the mesh at every step-size change (0.03% to 0.16% of the full factor on real designs; reproduced). `formulations` F4: keep a ladder of ratio 4 for inductive meshes. The first makes the second unnecessary on one lane. It conflicts with B2's one mesh factor for all lanes when lanes take different steps. Open.
- **f32 mesh factor.** `netlists`: no extra iteration on six sets, real grids at condition 1.2e6 to 1.8e6, and ASIC_100k at 1.5e11 needs 2 refinement steps. `literature`: 11 to 15 iterations at 9e8 to 9e10 on a weakly grounded toy, back to 2 at 9e12. The trigger is a nearly floating component, not the condition number as such. Keep a test and a fallback; do not write "free to 1e7" as a rule.
- **B6 against X6.** `crossfield` keeps "B6 otherwise" for parallel-in-time on H2; `hardware` demotes B6. Take `hardware`.
- **Vendor figures.** `literature` reads vendor claims of 4 to 12x as making ESpice's 1.5 to 4.5x "conservative". `hardware` shows two of three decks flip inside the model's own 30% band. Neither is a measurement; keep the cell at low confidence.

---

## 3. Citations

26 sources re-opened, chosen from those behind headline numbers. No direct quotations are reproduced here.

| # | Citation (lane) | Claim checked | Verdict |
|---|---|---|---|
| 1 | Yamazaki, Rajamanickam, Ellingwood, ICPP 2020 (`crossfield`) | up to 12.4x over cuSPARSE on a V100; diagonal-block inversion offered | number confirmed (19.5x on a P100 also given). The paper ties the 12.4x to its partitioned-inverse variant: attribution to X1 is loose |
| 2 | Singhee, Rutenbar, ISQED 2007 (`crossfield`) | 1.9 to 51x, three circuits, 31 to 403 variables, rank-correlation ordering, scrambling hurt | confirmed (1.9x to 51.2x) |
| 3 | NVIDIA cuBLAS emulation post (`hardware`) | up to 2.3x on GB200, up to 13x on RTX PRO 6000 Blackwell; Hopper not mentioned | confirmed. Round 2's "23x" is wrong |
| 4 | Jonsson, Lelong, arXiv 2109.08393 (`literature`) | four circuits, 5,000 to 9,000 runs, 1.2e3 to 6.8e7x, failure near 1e5 variables | confirmed. Speed-ups are against a theoretical Monte Carlo count; a 3.2x case at 1.3e-3 is in the same table |
| 5 | Chen, CKTSO, arXiv 2411.14082 (`hardware`) | factor 1.27 / 2.23 / 3.5 / 4.86x and solve 1.2 / 1.63 / 2.04 / 2.3x at 2 to 16 threads, Xeon Gold 6130 | confirmed |
| 6 | Świrydowicz et al., arXiv 2306.14337 (`hardware`) | factorisation 3.4x over MA57, solves about 40% slower, 1.05 to 1.4x overall; MI250X 1.8 to 2.4x | confirmed |
| 7 | Li, Shi, DATE 2005 (`literature`) | 3.05 / 4.47 / 7.61x, 18.02x, band 0.625 to 2.5, successive chord | confirmed |
| 8 | Carson, Higham, SISC 2018 (`literature`) | single factors: 1e8 plain, 1e16 GMRES-based; half: 1e4, 1e12 | confirmed (sufficient conditions) |
| 9 | Pothen, Alvarado 1992 (`literature`) | 10 to 40 factors, factor of 16 on average, eleven problems | confirmed |
| 10 | Demir, Liu, Sangiovanni-Vincentelli, ICCAD 1994 (`literature`) | m(m+1)/2 unknowns; 14 BJTs, 2,145 unknowns, 250 points, about 17 hours | confirmed |
| 11 | US 8,437,988 (`literature`) | conventional search takes typically 2 to 4 time points per crossing | confirmed |
| 12 | Jia et al., arXiv 1804.06826 (`hardware`) | 4, 8, 28, 19, about 193 cycles; 2,155 GB/s L2 | confirmed |
| 13 | Chen et al., TPDS 2015 (`hardware`) | equal to 10 NICSLU threads, 0.78x of 16; bandwidth bound; 51 to 54 GB/s; solves on the host, 3.16x | confirmed |
| 14 | Carson, Ma, arXiv 2612.11504 (`literature`) | 6 to 16 moduli, n = 256, block 32, MATLAB simulation | confirmed. "13 to 8" is a count of products per update, not of moduli |
| 15 | Gulati et al., ASP-DAC 2009 (`hardware`, `literature`) | 30 to 40x evaluation at 1M to 2M, single precision; 2.36x average, 1.35 to 3.07x; relative error 4.8e-5 | confirmed |
| 16 | SuperLU_DIST 3D triangular solve, SC23 (`formulations`) | 4.6 to 6.5x over CPU on A100s, one right-hand side; inverses precomputed | confirmed |
| 17 | Anzt, Chow, Dongarra, Euro-Par 2015 (`formulations`, `crossfield`) | K40; 7.84 ms against 0.10 ms; circuit matrix 4.65 against 26.57 ms; divergence warning | confirmed |
| 18 | AMD ROCm MI300 page (`hardware`) | 81.7 and 163.4 TFLOPS, 304 units, 5.3 TB/s, 4 MB L2; wave width absent | confirmed |
| 19 | Chen et al., INDUCTWISE, ICCAD 2002 (`formulations`) | 61x and 250x over SPICE3; positive definite nodal form on the reluctance matrix | confirmed |
| 20 | Narayan, Roychowdhury, TCAS-I 2003 (`timescales`) | transient needed 1,000 points per cycle, two orders slower | confirmed. The "order of the modulation index" sampling law could not be read on the copy served |
| 21 | US 6,577,992 (`prelayout`) | a dynamic state is shared only at identical voltages; priority 1999 | confirmed |
| 22 | GATSPI, arXiv 2203.06117 (`timescales`) | kernel 92 to 1,198x; application 5 to 680x; 1k to 2.3M gates; 32 cycles; activity 0.0008 to 1.2 | **different number**: the paper's own summary gives 28 to 1,198x for the kernel. The rest is confirmed. "Its smallest design gets its smallest gain" is then unproven |
| 23 | Börner, Güttel, arXiv 2506.11657 (`crossfield`) | 19 complex solves at 81k unknowns, over 10x faster | **not found** on the abstract page reached; qualitative statement only |
| 24 | Liang et al., arXiv 2505.02977 (`crossfield`) | AmgX 10 iterations and 68 ms against 40 and 527 ms on an A100 | **not found** on the page reached; the current version has another title; direction (multigrid preferable on structured problems) is stated |
| 25 | Kim, Jones, Horowitz, TCAS-I 2010 (`literature`) | 100 to 1,000x; error past 10% at 39% mismatch | **unreachable** (repository refused the fetch) |
| 26 | Dong, Texas A&M dissertation, WavePipe (`literature`) | 1.33 to 2.26x on 2 to 4 threads | **unreachable** within budget (search listing only) |

Tally: 21 confirmed (two with a caveat on what the number is attached to), 1 different number, 2 not found on the page reached, 2 unreachable. No invented citation was found.

---

## 4. Overclaims

Each line: where, what is stated, what the evidence supports.

**`netlists`**
1. DELTA, win table: "N3 on logic designs (37-67x on housekeeping)". One design, synthetic device values. The other logic-like inputs give 1.1 to 5.9x and 4.8 to 5.2x, and the memory array fails. A single data point stated as a class winner.
2. DELTA and REPORT: gains are multiply-add counts set beside the brief's cells as if they were speed-ups. The report says "counts" once at the top; the DELTA's win-table lines do not.
3. DELTA "Refuted: a V-cycle replaces the mesh factor at 1.3-1.6x the work": the test is pyamg's default aggregation, untuned, with stand-alone cycles that do not converge. It shows that a default hierarchy fails on these grids, not that multigrid does.

**`formulations`**
4. DELTA: "best challenger 238 / 310 steps ... 4.3x above the 3h tree bound", and the H2 "tie" between B1 + F1 and direct + F1 + F2. The F2 part is a bound computed from one root front with exact children at an assumed three iterations. A model stated beside measured counts.
5. DELTA "Confirmed: Round 2's H2 tie": rests on an argued time model with a chain-step constant measured on an RTX 4060.
6. DELTA "Confirmed: B7, extended to chain-like pre-layout decks": one 2,000-stage chain.
7. DELTA F2: "2-6 iterations, at 4.2-4.8x the factor's arithmetic": 4.2 to 4.8x is the cost at three iterations; at six it is about 8 to 9x.
8. All depth figures are on the synthetic family; real supernodal heights are 4 to 12 times larger (section 2a). The DELTA does not say so.

**`crossfield`**
9. DELTA: "Post-layout, H1 and H2: B1 plus X1" as a win-table entry. Counts on the synthetic family, on top of a B1 that fails on real designs, in a unit that halves the step count.
10. DELTA: "Published: up to 12.4x ... (Yamazaki et al.)" given as support for X1; see citation 1.
11. DELTA: "X5 ... up to about 30 parameters": measured at 6. The limit is argued from the number of terms.
12. DELTA: "Pre-layout sweeps: X11 lane-start predictor (2.00 to 1.27 iterations)": one 4-unknown circuit.
13. DELTA: "Parallel-in-time, H2: X6 ...; B6 otherwise": X6 is a solve count on windows with no sources and no edges, at 1,009 to 1,600 unknowns; it depends on the free-lane figure `hardware` withdraws.
14. REPORT top-ten table: confidence "medium-high" for X1 and X4 where the evidence is one synthetic family and one toy.

**`prelayout`**
15. DELTA "Refuted: 'Pre-layout: none; what remains is rules': P1-P4 are software and measured". Measured on a smooth toy model. On BSIM4 ESpice's bypass misses for a reason the bench does not have (eleven latch fields). "Challenged" is what the evidence carries.
16. DELTA: "Same-iterate duplicate device states: 96.6% (chain)" and P2 "6x (chain)" at bit equality: not reproduced (89.4%, 2.1x). SRAM (98.2%, 13x) is.
17. DELTA win table: "Cold operating point: P4 on the host for all three classes (4-9 evaluations per instance against 92-1,531 or failure)". The range is the logic row. On five of nine circuits plain Newton or a node clamp equals or beats P4 by one or two evaluations. The report itself says the limiter column understates the incumbent. A toy result entered as a winner.
18. DELTA win table: "P3 as a mode (0.69-0.79 ...)": four toy circuits; rho 0.37 is ESpice's flop ratio for BSIM4, not a measurement on this bench (which timed 0.62); ESpice's corpus evidence against the same shape is not weighed (section 2f).

**`timescales`**
19. DELTA win table: "S1 on H0 (8.3-69x unknown-solves, linear toy)". Linear RC circuits of 400 unknowns; unknown-solves only; device evaluations, sub-factor rebuilds and nonlinear devices are outside the count; ESpice's failing ladder was not reproduced. A count on a toy entered as a win.
20. DELTA: "PNOISE in A09 is verified ... Remove 'not independently verified'". Verified by two more numerical routes written by the same agent on the same device and noise models (one route within 0.001%, the Monte Carlo ratio 1.5 sigma away). That verifies the method on that circuit. It is not a check against another simulator. Reword, do not delete.
21. DELTA: "Mixed-signal: B5 + S2 (engine runs per event 3.0-5.3 to 1)". Needs a non-zero minimum response delay; VerA's default is zero, where S2 gives nothing. The digital block and its 150 ps delay are synthetic.
22. DELTA "Confirmed: B5 at scale": one synthetic generator, 10 to 10,000 gates, 49 to 152 pins.
23. REPORT 4.1: GATSPI's kernel range (citation 22).

**`hardware`**
24. DELTA "Refuted" list: the four items are refuted by arithmetic on datasheet numbers and an estimated L2 rate. The qualitative points stand (2c); the replacement magnitudes (4 to 13, 20 to 61, 0.8 to 12x) are argued and should carry that label wherever they are copied.
25. DELTA: "'Flat past 8 threads' was never measured": one ESpice note says so; a code comment says it was measured flat or worse on the hybrid CPU (2c).
26. DELTA: "On a server host, H1 is CPU lanes": from core-count arithmetic the report itself calls unverified.

**`literature`**
27. DELTA: "about 16x fewer dependent steps (published)" for the depth row: structural matrices under minimum degree, 1992; no circuit matrix.
28. DELTA: tails "1e3 to 7e7x fewer runs": against a theoretical count; the 3.2x case is left out; the contrast with "120x at 3 sigma" mixes sigma levels.
29. REPORT 1.10 and 3: "Confidence ... medium (three sources, all vendors)" and "ESpice's model looks conservative". Vendor statements without a benchmark.
30. DELTA: "the f32 factor is free to kappa of about 1e7": the tested points jump from 9.3e6 to 9.2e8, and the count returns to 2 at 9e12. One 2,304-node toy.

**`toolchain`**
31. DELTA: "Decision 1, reword: 0.17.1 costs almost nothing in compilation" and "Refuted: VerA output and ESpice code will not compile unchanged". 7.5% of ESpice's lines, no generated device, no compiler, no build script, lazily analysed (2e).
32. DELTA: "Width 4 is byte-identical to width 1 over 4.2 million elements": two kernel bodies. True for those; the general statement needs the oracle per kernel.
33. REPORT 2d: the second quoted compile error is in no log.

**`sources`**
34. None found. Its three "refuted" rows check out. Its "Back-port `@Int`" line is stale against `toolchain`.

---

## 5. Reconciled state

Only what survived sections 1 to 4. Labels: **Em** ESpice-measured, **Emod** ESpice-model, **M** measured in round 3 and reproduced here (counts unless stated), **P** published and re-opened here, **A** argued. Confidence: high / medium / low, for the cell as worded.

### 5.1 Win table

| Problem class | H0: CPU | H1: consumer GPU | H2: datacenter GPU |
|---|---|---|---|
| Pre-layout, single circuit | Incumbent. Candidates behind kill tests: P1, P2. [Em; candidates M, toy] **medium** | Incumbent on the host; 1k to 4k-instance decks tie or lose on the card (0.76 to 1.32x). [Em] **high** | Incumbent on the host. Evaluation on the card 0.86 to 1.65x by model, 0.66 to 2.15x inside its error band: undecided. [Emod] **low** |
| Pre-layout sweeps | Incumbent lanes. [Em] **high** | Transient lanes only past about 2.7k to 4.8k points, against 8 laptop P-cores (0.51x at 1,024, 1.54x at 8,192). [Em] **medium**; on a many-core host: CPU lanes [A] **low** | Transient lanes 3.1 to 4.1x at 8,192 points against 8 laptop P-cores (2.4 to 5.3x inside the band). [Emod] win **medium**, figure **low**. OP, AC, PSS, HB lanes lose on any card: the host binds. [Em] **high** |
| Cold operating point | Incumbent ladder. Candidate: P4 (4 to 9 evaluations per instance on feed-forward logic and chains; no gain on five of nine circuits). [M, toy] **low** | Same: host work | Same: host work |
| Post-layout, single run | Nested-dissection direct is the reference (0.49 to 0.68 of AMD's flops on thick real matrices) [M] **high**. No registered winner. Candidates: N2 3 to 7x, B1 about 2x, N3 37 to 67x on one design and a failure on another. [M, real structure, synthetic device values] **low to medium** | As H0; the card joins only above ESpice's device-LU bar (up to 1.89x). [Em] **medium**. f32 mesh factor costs no iteration on six sets, behind a guard. [M] **medium** | Direct on the card: 1.5 to 4.5x by model for evaluation plus today's AMD-ordered LU against 8 laptop cores; 1.14 to 5.81x inside the band; one deck of three decided. [Emod] **low**. Nested dissection on a card: unmodelled |
| Post-layout corners and mismatch | Per-lane direct or torn Krylov. [M] **low** | The same | B2 as a candidate: 2.0 to 2.7x less per-lane work on real designs [M]; lanes priced by bytes, not by the FP64 pipe [A]. **low** |
| Widely separated time scales | Incumbent. Candidates: S1 for a persistent local fast set (linear toy); S4 for autonomous carriers (toy, and P). Forced carriers and converters: incumbent. [M, toy] **medium** for the incumbent default | Incumbent. [A] **high** | Incumbent. [A] **high** |
| Mixed-signal | B5: 2.0 to 3.7x fewer steps, 0.93 to 1.62x Newton iterations, no event rejection, 10 to 10,000 gates [M, toy; Em 165 against 583 steps]. S2 only where devices declare a response delay. **medium** | B5, host-bound. [A] **medium** | B5, host-bound. [A] **medium** |
| Periodic and RF | Incumbent (block-diagonal harmonic balance, matrix-free shooting, adjoint PNOISE). [M, toy] **medium** | Incumbent; lanes lose (0.27 to 0.39x). [Em] **high** | Incumbent; lanes lose by model (0.27 to 0.49 ceiling). [Emod from Em host seconds] **high** |
| Ensemble moments | B4: 581x fewer passes than plain Monte Carlo for the mean; 1.68x above the floor of its own control variate under iid sampling. Options: Sobol point sets, surrogate control variate. [M, 6-parameter toy; P for Sobol at 31 to 403 variables] **medium** for the structure, **low** for magnitudes | B4. **low** | B4; per-sample ratio about 27x by model, absolute time optimistic. [A] **low** |
| Ensemble tails | Importance sampling as an estimator plug-in: 1.2e3 to 6.8e7x fewer runs below 1e-4, 3.2x near 1e-3, failure near 1e5 variables. [P] **medium**. Combination with B4 untested | The same | The same |
| Noise at one instant | A6 (one forward and one backward sweep; the forward alternative carries m(m+1)/2 unknowns per step [P]). Needs jump matrices at events [A]. [M, toy, earlier rounds] **medium** | A6 | A6 |
| Stationary noise | Incumbent. **high** | Incumbent | Incumbent |
| Parallel-in-time | Nothing. Hook: time pipelining (published 1.3 to 2.3x on tiny circuits; not re-opened here) | Nothing | Nothing registered. Hooks: B6 (0.8 to 12x re-priced, at its own kill line) [A] **low**; X6 for linear windows (4 to 5 parallel complex solves against 6 to 16 sequential; solve counts) [M] **low** |

### 5.2 Candidates to register (each with its kill experiment and a fallback to the incumbent)

1. Nested-dissection ordering for thick blocks (exact class). Reproduced on real structure.
2. B5 step machine: TR-BDF2 with event location on the interpolant; the defect audit must keep its charge between slabs (2.3 to 4.7x error otherwise; reproduced).
3. A6, with event records that carry what a jump matrix needs.
4. B4, with a point-set interface (iid default until the ordering question is settled) and an importance-sampling plug-in for tails.
5. One torn-Krylov registration covering B1 and N2 (same hooks; N2 adds coupling capacitors as an element class), with a measured fallback to nested-dissection direct. Not a default.
6. P1 (bypass that admits the first iterate) and P2 with bit-equal keys (exact class; 13x on the SRAM, 2.1x on the chain, nothing on analog).
7. P4 as an operating-point initialiser: the published point still passes the unchanged acceptance test.
8. S4 (warped envelope) as the envelope solver for autonomous circuits: published method, toy confirmation.
9. Planner rule H1 (host-ceiling gate): decided 9 of 20 recorded decks, all correctly (reproduced).

### 5.3 Hooks only

F1 / X1 / L1 as one hook (a factor exposes three solve forms: replay, level schedule, inverse products); F2 / X2 front refresh; F3 / X3 chain-free preconditioners; F4 nodal-companion mesh block; N3; B2; B3 (its width precondition is now met on real matrices: fronts of 615 to 2,200); B6; X6; X5; X11; S1; S2 (needs `min_response_delay` from VerA); S3; S7; L2; P3 (owner decision first); deflation for further operating points (P5, X9); T1 argument block; T2 packed `log1p`; H2 to H4 machine-file and planner rules; time pipelining; randomised Cholesky as a fallback for irregular blocks; A7 for junctions only; B7; B8; A3.

### 5.4 Dead (measured, and reproduced here unless marked)

A7 extended to MOS (fails 7 of 9); one-iterate accept (fires on at most 10% of steps); linearly implicit single-solve steps (2.2x error on logic); three-dimensional tables for device evaluation (17 MB and 512 gathered bytes per output at reltol 1e-3); N1; flat tearing (17 to 1,128x) and port reduction (1.15x); sparse tableau, loop analysis and MONA as the core formulation; Jacobi, FSAI and local-inverse replacements of one block's triangular solves (divergence, or 10 to 98 outer iterations against 4); randomised Cholesky and tree sparsifiers on regular meshes (30 to 80 against 4); equality saturation as a lever (1%); the integral phase condition; a time-domain sweep preconditioner alone; cycle-map envelope following on a converter (0.33 to 1.61x); multirate correction without promotion, and LTE-only acceptance (15 to 80x error); single-direction gradient alignment for Sobol; "55 to 263" as a free-lane count and B6's 7 to 57x (by arithmetic, not by measurement); B1's 15 to 48x and B2's 46x as expectations for extracted designs.

### 5.5 Corrections the brief needs

1. 2.2: `development` is not a superset of `main` (206,185 against 132,426 lines; different frontend).
2. 2.2: the device-LU bar is n >= 10,000 and (F >= 50M or (F/n >= 500 and F >= 5M)); source constants. Host LU is "at least" 50 to 76%.
3. 2.2: block low-rank is 0.13 to 0.20 of dense flops and 0.19 to 0.26 of bytes, with 8 to 11 GMRES iterations.
4. 2.2 closed list: three items come from `TODO.md` Part B; 07's reopen bar for stale-LU GMRES is "more than about 10 solves"; "one-solve linear steps" must not close ESpice's C3.
5. 2.2: "flat past 8" becomes "flat or worse past 8 lanes on the hybrid laptop CPU by a code comment; not measured under the current engine".
6. 2.3: `Context.info()` is in abd75e4's source but undocumented there; "arguments unchecked" applies to raw kernels.
7. 2.3, 3, 4.3: `@Int` exists in 0.17.1 and `lanes.zig` compiles unchanged; delete the back-port note. Item 4 of the toolchain list: the wording at the end of section 2(e).
8. 2.4: validation is opt-in; `batch_ok` falls to any pinned lane; add `batch_lead` and `batch_inst`; the digital device runs its own engine and its D2A bridge stamps inside Newton.
9. 2.5 H2 rule: "55 to 263" is the FP64-pipe count; ESpice's row ends the lanes at the L2. Drop the single free-lane figure.
10. 2.5 win table: the 1.5 to 4.5x is evaluation plus today's AMD-ordered device LU against 8 laptop cores. Add "against 8 laptop P-cores" to every H1 and H2 lane figure.
11. 2.5: "about 1.4 times its floor" is the evaluation phase on thick-factor decks.
12. 2.5 depth: 291 to 517 columns becomes 1,085 to 2,974 columns and 120 to 408 supernodes at 100k to 150k unknowns; "nothing shortens it" becomes the sentence at the end of 2(a).
13. 2.5 work: 232 to 455 times nnz(A) becomes 179, 813 and 7,985 on three real designs.
14. 2.5 precision list, item 3: the widest front is 615 to 2,200 on real matrices, with 67 to 99% of the flops in columns at least 256 wide. Item 2: the Blackwell workstation figure is 13x, not 23x. Item 5: "no accuracy number is introduced" is contested by `14-precision.md`; point to the open decision.
15. 2.5 winners: B1, B2 and B6 lose their headline numbers (2b, 2c). B4's "1.68x" gets its qualifier (2g). Add the rows "Cold operating point", "Periodic and RF", and the moments and tails split.
16. 2.1 and 4.10: the PNOISE figure is confirmed by two further in-house routes (20.9988 against 20.9989 to 20.9991; Monte Carlo ratio 1.0144 +- 0.0014 against 1.0122); not checked against another simulator.
17. 4.9: ESpice leaves raw FLOP rates out of its price on purpose. 4.10: `placement.tsv` has 13 decks, passes ties inside the margin, and holds no post-layout, LU, lane or tiny deck.
18. Toolchain facts to add: Gompute abd75e4 on 0.17.1 gives 75 of 83 passed, 7 skipped, 1 failed (a 2-ulp comparison with the host libm, the same on 0.17.0); a globbed registry needs `dependOnDirectoryContents`; lane width is a per-kernel machine-file entry; f64 `log1p` runs one lane at a time.
19. The statement in 2.5 that every script "reproduces the numbers quoted here" should now name the two `prelayout` figures that do not (section 1, rows 1 and 2), if they are quoted.

### 5.6 Open decisions for the owner

1. Does decision 6.2 lift "no accuracy number of the simulator's own" for this core? It gates B1, N2, N3, B4, L2, F2, X2 and tolerance-keyed bypass. The alternative is stop tests derived from `abstol` and `reltol`.
2. P3: is a held-factor confirm with a values-only residual admissible as a mode, given that ESpice rejected the same shape after corpus failures?
3. Post-layout: register the torn-Krylov family now as a non-default candidate, or wait for a kill test on a flattened real deck with production models?
4. Rounding-class solve forms (inverted pivot blocks) on by default on GPU backends?
5. Mesh-factor refresh: at every step-size change, or a ladder; and how B2 shares one mesh factor across lanes with different steps.
6. Default bypass key: bit-equal or tolerance.
7. Ensemble defaults: point set (iid, ordered Sobol, scrambled Sobol with replicates) and the tail estimator.
8. Time pipelining against ESpice's closed "speculative retry lanes".
9. Reference host for the placement oracle (laptop, server, or both); whether HIP kernels may ever be auto-placed before a card has passed the bitwise oracle.
10. Toolchain: explicit kernel parameters or one argument block; where a packed `log1p` lives; whether to adopt ESpice's "nothing is CPU-only" and "no environment variable chooses" rules.
11. S1's leftover charge: apply at slab end or carry.
12. A legal review of US 8,437,988 against B5's event location.
13. Requests to VerA that several candidates depend on: a residual-only entry point returning f and q, a gate-charge mask, coupling capacitors as an element class, `min_response_delay`, an instance-class id.
14. The one GPU session that would settle most low-confidence cells is `hardware`'s plan (about four hours on an A100): microbenchmarks, the 20 recorded decks on the card and on its own host, and a batched refactor at 1 to 256 lanes.
