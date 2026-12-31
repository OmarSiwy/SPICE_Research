# The core against stock ngspice 45.2 with OpenMP on 32 cores (FIDELITY.md W14, and W1's pool numbers)

The comparison of `research/vs-ngspice` (13 cases; the same circuits, decks, answers and tolerances; `compare.py` unchanged) run on a 32-core AVX-512 host at 1, 2, 4, 8, 16 and 32 workers, against stock ngspice 45.2 built with OpenMP at the same thread count, with ngspice built without OpenMP beside it. The core is `main` at 8e39dfe. Every number is a median of 5 interleaved runs in one Modal CPU container; each run's values are in `runs/<run>/cases/<case>.json`.

Ratio = ngspice's analysis time / the core's build + run, as `compare.py` defines it (above 1: the core is faster). "OMP kt" is ngspice with OpenMP at k threads, "serial" is ngspice built with `--disable-openmp`, "kw" is the core at k workers.

## Summary

- **Host:** AMD EPYC 9654 (Zen 4), a KVM guest with 32 vCPUs used as 32 cores, AVX-512 (F, DQ, CD, BW, VL, IFMA, VBMI, VBMI2, VNNI, BITALG, VPOPCNTDQ, BF16; 256-bit datapaths), 64 GB. Two containers measured (r2 with the archive's drivers, r4 with drivers built on this host's calibrated machine file); r4's container ran about 1.5x slower for both programs, so the two agree in ratios, not in milliseconds.
- **Answers:** every case agrees with ngspice at every worker count; the core's rows are bitwise identical from 1 to 32 workers; OpenMP ngspice's answers equal serial ngspice's exactly.
- **Stock ngspice's OpenMP** speeds up the BSIM4-heavy cases: at 16 threads 1.5x (`tran_post_200`) to 3.6x (`tran_chain_10k`; 4.8x at 32), operating points of chains 1.2x to 2.8x, sweeps 1.7x; nothing on AC or the mesh (0.75 to 1.06x).
- **The core at its best count (r2):** against ngspice OMP at its best thread count, 3x or more on 2 of 13 cases (`op_chain_10k` 4.4, `ac_cs_1001` 3.1); against serial ngspice, on 5 (`op_chain_1k` 3.4, `op_chain_10k` 14.9, `tran_chain_10k` 5.2, `tran_post_2k` 3.1, `ac_cs_1001` 3.1). Transients of 100 to 1,000 transistors, the sweeps and the mesh stay below 1 against OMP. r4: 2 against OMP, 4 against serial (`tran_post_2k` 1.9 there).
- **Why the core scales little:** it evaluates one device batch per pool run (2 instances on chain operating points, 39 to 161 on transients), and a fork and join costs 11 to 29 us at 2 to 16 workers on this host (the first helper's wake 4.6 to 9.3 us; after 1 ms idle, 58 to 85 us at 16). Evaluation reaches 8x at 16 workers on `tran_chain_10k`, 2.4 to 2.6x on `tran_chain_1k`, 1.0x on `tran_chain_100`, while the BSIM4 kernel itself on a million instances scales 24 to 30x at 32 threads (the calibration).
- **FIDELITY.md:** the 1-worker ratios carried over from the 2-vCPU host (most moved toward the core). W1's 14x and 10x evaluation at 16 cores did not hold for today's pool, and its premise, a sub-microsecond fork and join, is 10 to 30x off on this host. Moved onto the owner's comparator (ngspice OMP at 16 threads), section 2's 16-core estimates reach 3x on 7 of 13 cases with the core fixes and on 10 of 13 with VerA's W11 added (section 8).
- **Spend:** 5 containers, about 3,500 s of container wall time (3,906 s of app time) of the 10,800 s allowed (SPEND.md).

## 1. The host

| Container | CPU | Used for |
|---|---|---|
| p1, r2, r3, r4 | AMD EPYC 9654 96-Core (Zen 4, family 25 model 17 stepping 1), KVM guest, 32 vCPUs, 64 GB, 2.4 GHz nominal; L3 2 x 32 MiB | every measurement (one CPU fingerprint, `579de3e283966ad4`) |
| r1 | AMD EPYC 9755 128-Core (Zen 5, family 26 model 2) | host recorded only (the run stopped on a script bug) |

- **AVX-512:** `runs/*/host.txt` holds `lscpu`, `lscpu -e` and the flags of every container.
- **Cores.** The guest reports 1 thread per core, yet `lscpu` lists 16 L1 and L2 instances for 32 CPUs, as if pairs shared a core. Timing says they do not: CPU 0 run beside each other CPU slows by 0.998 to 1.004 (`siblings.tsv`); all 32 at once slow by 1.16 (r2), 1.00 (r3) and 1.03 (r4). Every process was pinned with `taskset` to CPUs 0 to k-1. One caution: the test loop turned out to be bound by its loads, stores and loop control (about 2 cycles a multiply-add pair), not by the arithmetic ports, so a hyperthread pair would show about 1.2 rather than 2 and `cores.py`'s threshold of 1.5 would not catch it; no pair showed even 1.01. Sixteen, FIDELITY's target, is the clean count; r2's 1.16 at 32 says the 32 column may carry some sharing.
- **Against the 2-vCPU bench host** (Sapphire Rapids class, research/vs-ngspice): one thread here is slower, by 1.0 to 1.4x for the core and 1.0 to 1.9x for serial ngspice in r2, and by about 1.5x more in r4.
- **Noise.** The host is shared. Single-threaded memory-heavy runs moved by up to 2x between runs of one case (serial ngspice on `tran_chain_10k`: 8.6 to 16.4 s in r2; `tran_post_2k`: 1.9 to 4.2 s), and three calibrations measured 68, 177 and 60 GB/s of stream bandwidth. The runs interleave (serial, then OMP and the core at each count, then the next run), and the best-count tables also give the median of per-run ratios ("paired"), which such drift moves less.

## 2. What was built and how it ran

- **The core:** 8e39dfe, `zig build -Drelease` (ReleaseFast, production models inline, native CPU) of `research/vs-ngspice/driver.zig`, unchanged; the four production models are ESpice 9578555's, fetched and checked against `models.sha256`. Two builds of the driver: on the archive's machine file (`bench/bottleneck/machine.zon`, the 2-vCPU bench host's: r2) and on this host's calibrated file (`runs/run-4/machine.zon`: r4; section 5).
- **ngspice:** 45.2 at 724dc77, the round-4 commit, fetched clean from upstream with its hash checked (the local tree at /home/claude/work/r4 carries a timing patch), configured as round 4 was except for OpenMP:
  - OMP: `--disable-debug --without-x --with-readline=no --enable-klu --disable-xspice --disable-cider --disable-osdi`, giving `#define USE_OMP 1` with libgomp linked.
  - serial: the same plus `--disable-openmp`; no `USE_OMP`, no libgomp.
- **ngspice's thread count:** ngspice does not read `OMP_NUM_THREADS`; `cktsetup.c` calls `omp_set_num_threads` with the front-end variable `num_threads` (2 when unset). Each OMP deck sets `set num_threads=k` after `.control`, and the environment carries `OMP_NUM_THREADS=k` as well.
- **The runs (`measure.py`):** per case, 5 runs of: serial ngspice on CPU 0, then for k = 1, 2, 4, 8, 16, 32 OMP ngspice at k threads and the core at k workers, each pinned to CPUs 0 to k-1; then one run of the probe build per k for the region split. Checks: the core's answers against serial ngspice's with `compare.py`'s tolerances at every k; the core's rows at every k against its rows at 1 worker, bitwise; OMP ngspice's answers against serial ngspice's.

## 3. The core as built from the archive (r2)

The archive's drivers plan against the bench host's machine file (2 cores, no measured `threads` row, so the plan reads `threads 1`, "the build's default"); the pool still runs every batch on all k workers, as the plan's thread count only prices.

**Times, ms (medians).**

| Case | ngspice serial | core 1w; OMP 1t | core 2w; OMP 2t | core 4w; OMP 4t | core 8w; OMP 8t | core 16w; OMP 16t | core 32w; OMP 32t |
|---|---|---|---|---|---|---|---|
| `op_chain_100` | 2.51 | 2.24; 2.61 | 2.39; 3.06 | 2.28; 2.49 | 2.31; 2.19 | 2.31; 2.12 | 2.37; 2.40 |
| `op_chain_1k` | 70.8 | 22.4; 72.9 | 21.4; 48.0 | 21.9; 52.9 | 21.1; 40.0 | 21.3; 33.6 | 22.4; 31.6 |
| `op_chain_10k` | 2,832 | 227; 3,291 | 208; 2,691 | 195; 1,684 | 190; 1,286 | 190; 998 | 192; 829 |
| `tran_chain_100` | 52.5 | 83.8; 56.2 | 84.3; 66.6 | 84.2; 44.1 | 84.1; 34.3 | 83.9; 28.7 | 84.6; 26.7 |
| `tran_chain_1k` | 568 | 841; 602 | 794; 674 | 665; 440 | 591; 311 | 567; 247 | 625; 227 |
| `tran_chain_10k` | 14,326 | 10,096; 14,061 | 6,180; 8,659 | 4,204; 6,216 | 3,221; 4,575 | 2,772; 4,012 | 3,134; 3,007 |
| `tran_post_200` | 143 | 180; 150 | 206; 171 | 202; 126 | 210; 102 | 220; 93.6 | 243; 81.9 |
| `tran_post_2k` | 3,242 | 1,873; 2,826 | 1,456; 2,247 | 1,138; 1,910 | 1,075; 1,262 | 1,060; 1,562 | 1,169; 1,027 |
| `dc_sweep_64` | 19.1 | 73.4; 20.5 | 62.9; 23.7 | 54.3; 16.3 | 54.2; 13.5 | 56.1; 11.2 | 68.0; 45.3 |
| `dc_sweep_1024` | 176 | 1,482; 189 | 897; 237 | 628; 159 | 517; 125 | 467; 103 | 501; 130 |
| `ac_cs_1001` | 1.71 | 0.55; 1.70 | 0.66; 1.84 | 0.65; 1.90 | 0.75; 2.03 | 0.87; 2.27 | 0.98; 2.81 |
| `ac_amp_100` | 23.7 | 21.7; 23.6 | 17.7; 23.9 | 16.2; 23.8 | 15.2; 24.2 | 15.0; 24.2 | 14.3; 24.7 |
| `op_mesh_1k` | 183 | 525; 185 | 515; 186 | 527; 198 | 519; 177 | 494; 173 | 535; 184 |

**Ratios at the core's best count.** "3x vs OMP?" asks for 3 against ngspice OMP at its own best thread count.

| Case | Best core count; core ms [range] | ngspice OMP at that count; best OMP (threads) | Ratio vs OMP same count (paired); vs best OMP | Ratio vs serial (paired) | 3x vs OMP? | Answers; bitwise 1 against N |
|---|---|---|---|---|---|---|
| `op_chain_100` | 1; 2.24 [2.20, 2.25] | 2.61; 2.12 (16) | 1.16 (1.16); 0.94 | 1.12 (1.12) | no | agree at every count; yes |
| `op_chain_1k` | 8; 21.1 [20.9, 22.2] | 40.0; 31.6 (32) | 1.89 (1.89); 1.50 | 3.35 (3.35) | no | agree at every count; yes |
| `op_chain_10k` | 8; 190 [188, 197] | 1,286; 829 (32) | 6.77 (6.77); 4.36 | 14.89 (14.79) | yes | agree at every count; yes |
| `tran_chain_100` | 1; 83.8 [83.6, 85.6] | 56.2; 26.7 (32) | 0.67 (0.67); 0.32 | 0.63 (0.63) | no | agree at every count; yes |
| `tran_chain_1k` | 16; 567 [558, 598] | 247; 227 (32) | 0.44 (0.44); 0.40 | 1.00 (1.00) | no | agree at every count; yes |
| `tran_chain_10k` | 16; 2,772 [2,525, 2,953] | 4,012; 3,007 (32) | 1.45 (1.39); 1.08 | 5.17 (5.40) | no | agree at every count; yes |
| `tran_post_200` | 1; 180 [178, 180] | 150; 81.9 (32) | 0.84 (0.84); 0.46 | 0.80 (0.80) | no | agree at every count; yes |
| `tran_post_2k` | 16; 1,060 [1,040, 1,226] | 1,562; 1,027 (32) | 1.47 (1.27); 0.97 | 3.06 (3.04) | no | agree at every count; yes |
| `dc_sweep_64` | 8; 54.2 [51.9, 62.7] | 13.5; 11.2 (16) | 0.25 (0.26); 0.21 | 0.35 (0.35) | no | agree at every count; yes |
| `dc_sweep_1024` | 16; 467 [439, 484] | 103; 103 (16) | 0.22 (0.22); 0.22 | 0.38 (0.38) | no | agree at every count; yes |
| `ac_cs_1001` | 1; 0.55 [0.54, 0.62] | 1.70; 1.70 (1) | 3.12 (3.14); 3.12 | 3.12 (3.09) | yes | agree at every count; yes |
| `ac_amp_100` | 32; 14.3 [14.2, 17.2] | 24.7; 23.6 (1) | 1.73 (1.70); 1.65 | 1.65 (1.65) | no | agree at every count; yes |
| `op_mesh_1k` | 16; 494 [488, 603] | 173; 173 (16) | 0.35 (0.35); 0.35 | 0.37 (0.38) | no | agree at every count; yes |

**Ratio at each count:** against ngspice OMP at the same count; against serial ngspice.

| Case | 1 | 2 | 4 | 8 | 16 | 32 |
|---|---|---|---|---|---|---|
| `op_chain_100` | 1.16; 1.12 | 1.28; 1.05 | 1.09; 1.10 | 0.95; 1.09 | 0.91; 1.09 | 1.01; 1.06 |
| `op_chain_1k` | 3.25; 3.15 | 2.24; 3.30 | 2.42; 3.24 | 1.89; 3.35 | 1.58; 3.31 | 1.41; 3.16 |
| `op_chain_10k` | 14.50; 12.48 | 12.92; 13.60 | 8.62; 14.50 | 6.77; 14.89 | 5.24; 14.88 | 4.31; 14.73 |
| `tran_chain_100` | 0.67; 0.63 | 0.79; 0.62 | 0.52; 0.62 | 0.41; 0.62 | 0.34; 0.63 | 0.32; 0.62 |
| `tran_chain_1k` | 0.72; 0.68 | 0.85; 0.72 | 0.66; 0.85 | 0.53; 0.96 | 0.44; 1.00 | 0.36; 0.91 |
| `tran_chain_10k` | 1.39; 1.42 | 1.40; 2.32 | 1.48; 3.41 | 1.42; 4.45 | 1.45; 5.17 | 0.96; 4.57 |
| `tran_post_200` | 0.84; 0.80 | 0.83; 0.69 | 0.62; 0.71 | 0.48; 0.68 | 0.43; 0.65 | 0.34; 0.59 |
| `tran_post_2k` | 1.51; 1.73 | 1.54; 2.23 | 1.68; 2.85 | 1.17; 3.02 | 1.47; 3.06 | 0.88; 2.77 |
| `dc_sweep_64` | 0.28; 0.26 | 0.38; 0.30 | 0.30; 0.35 | 0.25; 0.35 | 0.20; 0.34 | 0.67; 0.28 |
| `dc_sweep_1024` | 0.13; 0.12 | 0.26; 0.20 | 0.25; 0.28 | 0.24; 0.34 | 0.22; 0.38 | 0.26; 0.35 |
| `ac_cs_1001` | 3.12; 3.12 | 2.81; 2.60 | 2.91; 2.62 | 2.72; 2.29 | 2.60; 1.95 | 2.88; 1.75 |
| `ac_amp_100` | 1.09; 1.09 | 1.35; 1.34 | 1.47; 1.46 | 1.59; 1.56 | 1.61; 1.57 | 1.73; 1.65 |
| `op_mesh_1k` | 0.35; 0.35 | 0.36; 0.36 | 0.38; 0.35 | 0.34; 0.35 | 0.35; 0.37 | 0.34; 0.34 |

**Scaling against 1 worker or 1 thread:** the core's whole run; its evaluate region (probe build); ngspice OMP.

| Case | 2: core; evaluate; OMP | 4: core; evaluate; OMP | 8: core; evaluate; OMP | 16: core; evaluate; OMP | 32: core; evaluate; OMP |
|---|---|---|---|---|---|
| `op_chain_100` | 0.94; 1.0; 0.85 | 0.99; 1.0; 1.05 | 0.97; 1.0; 1.19 | 0.97; 1.0; 1.23 | 0.95; 1.0; 1.09 |
| `op_chain_1k` | 1.05; 1.1; 1.52 | 1.03; 1.2; 1.38 | 1.06; 1.1; 1.82 | 1.05; 1.2; 2.17 | 1.00; 1.1; 2.31 |
| `op_chain_10k` | 1.09; 1.1; 1.22 | 1.16; 1.3; 1.95 | 1.19; 1.3; 2.56 | 1.19; 1.3; 3.30 | 1.18; 1.3; 3.97 |
| `tran_chain_100` | 0.99; 1.0; 0.84 | 0.99; 1.0; 1.28 | 1.00; 1.0; 1.64 | 1.00; 1.0; 1.96 | 0.99; 1.0; 2.10 |
| `tran_chain_1k` | 1.06; 1.2; 0.89 | 1.26; 1.6; 1.37 | 1.42; 2.0; 1.94 | 1.48; 2.4; 2.43 | 1.34; 2.0; 2.66 |
| `tran_chain_10k` | 1.63; 2.0; 1.62 | 2.40; 3.4; 2.26 | 3.13; 5.2; 3.07 | 3.64; 8.1; 3.50 | 3.22; 6.3; 4.68 |
| `tran_post_200` | 0.87; 0.9; 0.88 | 0.89; 1.4; 1.19 | 0.86; 0.8; 1.48 | 0.82; 0.8; 1.61 | 0.74; 0.6; 1.84 |
| `tran_post_2k` | 1.29; 1.5; 1.26 | 1.65; 2.3; 1.48 | 1.74; 2.8; 2.24 | 1.77; 3.3; 1.81 | 1.60; 2.6; 2.75 |
| `dc_sweep_64` | 1.17; 1.2; 0.87 | 1.35; 1.4; 1.26 | 1.35; 1.4; 1.53 | 1.31; 1.3; 1.83 | 1.08; 1.1; 0.45 |
| `dc_sweep_1024` | 1.65; 1.8; 0.80 | 2.36; 3.1; 1.19 | 2.87; 4.3; 1.51 | 3.17; 5.0; 1.83 | 2.96; 4.9; 1.45 |
| `ac_cs_1001` | 0.83; 1.1; 0.92 | 0.84; 1.2; 0.90 | 0.73; 1.2; 0.84 | 0.63; 0.9; 0.75 | 0.56; 1.0; 0.61 |
| `ac_amp_100` | 1.22; 1.0; 0.99 | 1.34; 1.0; 0.99 | 1.43; 1.0; 0.97 | 1.44; 1.0; 0.97 | 1.52; 1.0; 0.95 |
| `op_mesh_1k` | 1.02; 1.3; 1.00 | 1.00; 1.8; 0.93 | 1.01; 2.3; 1.05 | 1.06; 1.8; 1.07 | 0.98; 1.8; 1.01 |

**Evaluation batches.** One evaluate call is one device batch: a gather and an evaluation, each run on the pool (`device/assembly/root.zig`), so one or two forks and joins.

| Case | Evaluate calls | Instances a call | us a call at 1w | at 16w | Evaluate share of the 1w run |
|---|---|---|---|---|---|
| `op_chain_100` | 508 | 2 | 2.8 | 2.8 | 0.62 |
| `op_chain_1k` | 5,008 | 2 | 3.0 | 2.5 | 0.63 |
| `op_chain_10k` | 50,008 | 2 | 2.9 | 2.2 | 0.63 |
| `tran_chain_100` | 2,152 | 39 | 31.0 | 31.0 | 0.79 |
| `tran_chain_1k` | 6,652 | 125 | 101.5 | 42.6 | 0.80 |
| `tran_chain_10k` | 51,652 | 161 | 157.4 | 19.3 | 0.78 |
| `tran_post_200` | 2,426 | 59 | 46.5 | 58.4 | 0.63 |
| `tran_post_2k` | 11,426 | 126 | 99.5 | 30.0 | 0.64 |
| `dc_sweep_64` | 512 | 113 | 126.7 | 95.4 | 0.88 |
| `dc_sweep_1024` | 520 | 1796 | 2344.7 | 467.9 | 0.82 |
| `ac_cs_1001` | 9 | 1 | 4.9 | 5.3 | 0.08 |
| `ac_amp_100` | 20 | 50 | 53.1 | 52.3 | 0.05 |
| `op_mesh_1k` | 114 | 526 | 547.8 | 305.3 | 0.12 |

**Regions at 16 workers, ms** (probe build, one run; `runs/run-2/cases/*.json` has every count).

| Case | probe run ms at 16w | evaluate | assemble | factor | solve | symbolic | converge | step_control | commit_snapshot | output |
|---|---|---|---|---|---|---|---|---|---|---|
| `op_chain_100` | 2.23 | 1.40 | 0.03 | 0.01 | 0.04 | 0.62 | 0.01 | 0.00 | 0.00 | 0.05 |
| `op_chain_1k` | 22.3 | 12.8 | 0.59 | 0.04 | 0.52 | 6.70 | 0.08 | 0.00 | 0.00 | 0.56 |
| `op_chain_10k` | 191 | 109 | 1.80 | 0.25 | 4.92 | 65.2 | 0.81 | 0.00 | 0.00 | 4.29 |
| `tran_chain_100` | 84.0 | 66.6 | 6.19 | 0.80 | 0.52 | 0.63 | 2.51 | 0.43 | 0.30 | 0.18 |
| `tran_chain_1k` | 577 | 283 | 140 | 7.26 | 4.98 | 7.33 | 24.5 | 30.2 | 2.39 | 2.65 |
| `tran_chain_10k` | 2,792 | 997 | 483 | 84.0 | 50.5 | 65.5 | 255 | 90.6 | 24.1 | 26.6 |
| `tran_post_200` | 217 | 142 | 19.5 | 11.0 | 8.10 | 2.06 | 4.76 | 6.53 | 5.08 | 3.46 |
| `tran_post_2k` | 1,048 | 343 | 129 | 102 | 79.9 | 18.1 | 53.9 | 88.2 | 50.2 | 26.9 |
| `dc_sweep_64` | 58.4 | 48.8 | 2.83 | 0.19 | 1.67 | 0.68 | 0.29 | 0.00 | 0.00 | 0.07 |
| `dc_sweep_1024` | 464 | 243 | 102 | 2.11 | 57.7 | 0.71 | 4.72 | 0.00 | 0.00 | 0.60 |
| `ac_cs_1001` | 0.80 | 0.05 | 0.11 | 0.29 | 0.07 | 0.04 | 0.00 | 0.00 | 0.00 | 0.11 |
| `ac_amp_100` | 14.5 | 1.05 | 4.29 | 4.42 | 0.39 | 0.66 | 0.04 | 0.00 | 0.00 | 2.10 |
| `op_mesh_1k` | 495 | 34.8 | 10.2 | 418 | 9.30 | 17.3 | 3.16 | 0.00 | 0.00 | 1.23 |

What the tables say:

- **Evaluation is the core's work** (62 to 92% of a 1-worker run, except AC at 5 to 9% and the mesh at 12%), and it scales only with the batch. Chain operating points evaluate P4's waves, 2 instances a call: 1 to 32 workers change nothing (the 1-worker ratios of 1.1, 3.2 and 12.5 are the method's). Transient chains evaluate 39, 125 and 161 instances a call: evaluation 1.0x, 2.4x and 8.1x at 16 workers. `dc_sweep_1024`'s 1,796-instance calls (lanes) reach 5.0x; the mesh's 526, 1.8x.
- **Past 8 or 16 workers most cases slow down.** Assembly and step control grow with the worker count on the small transients (`tran_chain_1k`: assemble 65 to 140 ms, step control 3.6 to 30 ms at 16), and `tran_post_200` is fastest at 1 worker.
- **What does not scale on either side:** the mesh's factor (418 of 495 ms at 16 workers) and AC.

## 4. Stock ngspice with OpenMP

Serial ngspice's time over OMP ngspice's at k threads (r2), and the largest difference between OMP's answers and serial's.

| Case | serial | OMP 1t | OMP 2t | OMP 4t | OMP 8t | OMP 16t | OMP 32t | OMP answers vs serial |
|---|---|---|---|---|---|---|---|---|
| `op_chain_100` | 2.51 ms | 0.96 | 0.82 | 1.01 | 1.15 | 1.19 | 1.05 | 0.0e+00 V |
| `op_chain_1k` | 70.8 ms | 0.97 | 1.47 | 1.34 | 1.77 | 2.10 | 2.24 | 0.0e+00 V |
| `op_chain_10k` | 2,832 ms | 0.86 | 1.05 | 1.68 | 2.20 | 2.84 | 3.42 | 0.0e+00 V |
| `tran_chain_100` | 52.5 ms | 0.93 | 0.79 | 1.19 | 1.53 | 1.83 | 1.96 | 0.0e+00 V |
| `tran_chain_1k` | 568 ms | 0.94 | 0.84 | 1.29 | 1.82 | 2.29 | 2.50 | 0.0e+00 V |
| `tran_chain_10k` | 14,326 ms | 1.02 | 1.65 | 2.30 | 3.13 | 3.57 | 4.76 | 0.0e+00 V |
| `tran_post_200` | 143 ms | 0.95 | 0.84 | 1.14 | 1.41 | 1.53 | 1.75 | 0.0e+00 V |
| `tran_post_2k` | 3,242 ms | 1.15 | 1.44 | 1.70 | 2.57 | 2.08 | 3.16 | 0.0e+00 V |
| `dc_sweep_64` | 19.1 ms | 0.93 | 0.81 | 1.18 | 1.42 | 1.71 | 0.42 | 0.0e+00 V |
| `dc_sweep_1024` | 176 ms | 0.93 | 0.74 | 1.11 | 1.40 | 1.71 | 1.35 | 0.0e+00 V |
| `ac_cs_1001` | 1.71 ms | 1.00 | 0.93 | 0.90 | 0.84 | 0.75 | 0.61 | 0.0e+00 V |
| `ac_amp_100` | 23.7 ms | 1.00 | 0.99 | 1.00 | 0.98 | 0.98 | 0.96 | 0.0e+00 V |
| `op_mesh_1k` | 183 ms | 0.99 | 0.99 | 0.92 | 1.04 | 1.06 | 1.00 | 0.0e+00 V |

- OpenMP in ngspice 45.2 parallelises the device load loop (BSIM4 here), so it pays where loading dominates: the transients and chain operating points, best at 10,000 transistors (3.6x at 16, 4.8x at 32). Nothing on AC (`ac_cs_1001` slows to 0.61 at 32) or the mesh (factor bound).
- At 1 thread the OMP build is 0 to 14% slower than the serial build on most cases; at 2 threads it is often slower than at 1.
- Outliers at 32 threads: `dc_sweep_64` took 10 ms in two runs and 45 to 70 ms in three, `op_chain_100` (r4) 24 ms against 3: OpenMP's threads wait at barriers, and any stolen vCPU stalls them all. Those points are in the medians as measured.

## 5. The core on this host's machine file (r4)

`driver.zig` plans "on this host's machine file", and the archive's file is the bench host's. In r4 the drivers were built again with `bench/bottleneck/machine.zon` replaced by r4's own calibration (in the container only; `remote.sh` phase `machine`). The plan then reads `threads 32` ("from the measured row of the binding kernel") and `lane_width w8` (no measured row; the build's default) on every case, where r2 read `threads 1` and `w1`, `w4` or `w8` "from the measured row of the binding kernel".

| Case | Serial ngspice ms: first; second | Best count: first; second | Ratio vs serial at best: first; second | vs OMP same count | vs best OMP | Lane width; threads in the plan: first / second |
|---|---|---|---|---|---|---|
| `op_chain_100` | 2.51; 3.88 | 1w; 2w | 1.12; 1.13 | 1.16; 0.88 | 0.94; 0.85 | w1; 1 / w8; 32 |
| `op_chain_1k` | 70.8; 106 | 8w; 2w | 3.35; 3.43 | 1.89; 2.26 | 1.50; 1.41 | w1; 1 / w8; 32 |
| `op_chain_10k` | 2,832; 4,182 | 8w; 8w | 14.89; 14.72 | 6.77; 5.81 | 4.36; 4.02 | w4; 1 / w8; 32 |
| `tran_chain_100` | 52.5; 81.7 | 1w; 4w | 0.63; 0.63 | 0.67; 0.45 | 0.32; 0.30 | w1; 1 / w8; 32 |
| `tran_chain_1k` | 568; 879 | 16w; 16w | 1.00; 1.10 | 0.44; 0.40 | 0.40; 0.37 | w1; 1 / w8; 32 |
| `tran_chain_10k` | 14,326; 13,106 | 16w; 16w | 5.17; 3.51 | 1.45; 1.07 | 1.08; 0.94 | w4; 1 / w8; 32 |
| `tran_post_200` | 143; 202 | 1w; 2w | 0.80; 0.79 | 0.84; 0.81 | 0.46; 0.45 | w1; 1 / w8; 32 |
| `tran_post_2k` | 3,242; 2,780 | 16w; 8w | 3.06; 1.86 | 1.47; 1.15 | 0.97; 0.99 | w1; 1 / w8; 32 |
| `dc_sweep_64` | 19.1; 29.6 | 8w; 8w | 0.35; 0.39 | 0.25; 0.22 | 0.21; 0.17 | w1; 1 / w8; 32 |
| `dc_sweep_1024` | 176; 273 | 16w; 16w | 0.38; 0.52 | 0.22; 0.23 | 0.22; 0.23 | w1; 1 / w8; 32 |
| `ac_cs_1001` | 1.71; 2.62 | 1w; 1w | 3.12; 3.17 | 3.12; 3.23 | 3.12; 3.23 | w8; 1 / w8; 32 |
| `ac_amp_100` | 23.7; 36.3 | 32w; 8w | 1.65; 1.96 | 1.73; 1.97 | 1.65; 1.96 | w1; 1 / w8; 32 |
| `op_mesh_1k` | 183; 283 | 16w; 16w | 0.37; 0.38 | 0.35; 0.36 | 0.35; 0.36 | w4; 1 / w8; 32 |

r4's container was slower for both programs (serial ngspice 1.5x on most cases), and the ratios agree with r2's within that container's noise: the machine file changes the plan's lane width and thread count, not what limits the scaling. r4's own tables are in `runs/run-4/` (`python3 -I report.py runs/run-4`).

**r4, ratios at the core's best count.**

| Case | Best core count; core ms [range] | ngspice OMP at that count; best OMP (threads) | Ratio vs OMP same count (paired); vs best OMP | Ratio vs serial (paired) | 3x vs OMP? | Answers; bitwise 1 against N |
|---|---|---|---|---|---|---|
| `op_chain_100` | 2; 3.43 [3.42, 3.53] | 3.01; 2.92 (16) | 0.88 (0.87); 0.85 | 1.13 (1.13) | no | agree at every count; yes |
| `op_chain_1k` | 2; 30.9 [30.9, 31.4] | 69.8; 43.6 (16) | 2.26 (2.26); 1.41 | 3.43 (3.43) | no | agree at every count; yes |
| `op_chain_10k` | 8; 284 [282, 288] | 1,650; 1,142 (32) | 5.81 (5.76); 4.02 | 14.72 (14.72) | yes | agree at every count; yes |
| `tran_chain_100` | 4; 130 [130, 130] | 57.9; 38.5 (16) | 0.45 (0.45); 0.30 | 0.63 (0.63) | no | agree at every count; yes |
| `tran_chain_1k` | 16; 801 [793, 827] | 317; 292 (32) | 0.40 (0.40); 0.37 | 1.10 (1.09) | no | agree at every count; yes |
| `tran_chain_10k` | 16; 3,735 [3,687, 3,835] | 4,014; 3,514 (32) | 1.07 (1.07); 0.94 | 3.51 (3.53) | no | agree at every count; yes |
| `tran_post_200` | 2; 256 [254, 258] | 207; 114 (32) | 0.81 (0.81); 0.45 | 0.79 (0.79) | no | agree at every count; yes |
| `tran_post_2k` | 8; 1,492 [1,487, 1,554] | 1,720; 1,472 (32) | 1.15 (1.14); 0.99 | 1.86 (1.86) | no | agree at every count; yes |
| `dc_sweep_64` | 8; 75.3 [74.7, 75.7] | 16.2; 13.2 (32) | 0.22 (0.22); 0.17 | 0.39 (0.39) | no | agree at every count; yes |
| `dc_sweep_1024` | 16; 528 [525, 543] | 121; 121 (16) | 0.23 (0.23); 0.23 | 0.52 (0.52) | no | agree at every count; yes |
| `ac_cs_1001` | 1; 0.83 [0.80, 0.83] | 2.67; 2.67 (1) | 3.23 (3.26); 3.23 | 3.17 (3.24) | yes | agree at every count; yes |
| `ac_amp_100` | 8; 18.5 [18.3, 19.5] | 36.6; 36.3 (1) | 1.97 (1.97); 1.96 | 1.96 (1.96) | no | agree at every count; yes |
| `op_mesh_1k` | 16; 740 [733, 744] | 264; 264 (16) | 0.36 (0.36); 0.36 | 0.38 (0.38) | no | agree at every count; yes |

## 6. The pool

`pool_probe.zig` runs `src/base/exec/pool.zig`'s `Pool.run` with one empty chunk per worker, 2,001 times per point, pinned to the first k cores: the whole run (fork and join), the time from entering `run` to the first and the last helper starting its chunk (wake), and from the last chunk's end to `run` returning (join). "Gap" is serial work on the caller between runs, long enough for helpers to sleep deeper. Medians in microseconds, r2; r4.

| Workers | Run, back to back | Wake, first helper | Wake, last helper (p90) | Join | Run after a 1 ms gap |
|---|---|---|---|---|---|
| 1 | 0.09; 0.14 | | | 0.03; 0.05 | 0.09; 0.14 |
| 2 | 10.9; 11.6 | 5.4; 5.7 | 5.4 (5.6); 5.7 (5.8) | 5.4; 5.8 | 20.2; 22.2 |
| 4 | 12.2; 16.9 | 4.6; 8.1 | 6.8 (7.0); 9.4 (9.6) | 5.4; 7.5 | 25.4; 35.2 |
| 8 | 13.9; 21.1 | 4.9; 7.7 | 8.4 (8.7); 13.3 (13.8) | 5.5; 7.7 | 33.8; 51.7 |
| 16 | 21.5; 28.8 | 6.5; 9.3 | 15.9 (18.2); 21.2 (21.6) | 5.5; 7.6 | 58.4; 84.8 |
| 32 | 34.9; 50.4 | 9.4; 12.6 | 29.1 (37.6); 43.4 (53.7) | 5.7; 7.7 | 95.4; 129.7 |

- A futex wake in this KVM guest costs 5 to 9 us (an interrupt to a halted vCPU), and a fork and join pays two: the helpers', then the caller's (the join column is one wake of the caller at every count). The bench host's file says 20 to 24 us for one wake there; W1 needs under 1 us, which A2's spinning run (0.93 us) met.
- That overhead is of the order of the work a 125 to 161-instance batch gives each of 16 workers (6 to 13 us); an evaluate call takes 19 to 26 us at 16 workers on `tran_chain_10k` (157 to 210 us at 1) and 43 to 61 us on `tran_chain_1k` (102 to 158 us at 1), section 3's scaling.
- The full rows are `runs/run-2/pool.tsv` and `runs/run-4/pool.tsv`.

## 7. The calibrated machine file

`zig build calibrate` (size full), pinned to the 32 cores, in r2, r3 and r4: `runs/run-2/machine.zon`, `runs/run-3/machine.zon` and `runs/run-4/machine.zon`, the last the one r4's drivers were built on. Each took 48 to 75 s.

| Row | r2 | r3 | r4 |
|---|---|---|---|
| cores; stream GB/s | 32; 68 | 32; 177 | 32; 60 |
| factor: ns a pair; width; gain at 32 threads | 0.53; w8; 1.00 | 0.53; w8; 1.00 | 0.82; w8; 1.01 |
| BSIM4 (`bsim4va`): ns an instance at 1,024; at 1,048,576; gain at 32 threads | 1,111; 1,325; 23.6 | 1,109; 1,308; 30.2 | 1,708; 2,007; 29.1 |
| PSP103: the same | 1,660; 1,851; 28.2 | 1,640; 1,795; 30.5 | 2,591; 2,752; 30.1 |
| MOS1; diode: gain at 32 threads | 16.3; 15.8 | 25.4; 22.7 | 20.5; 25.1 |
| digital primitives (`rt`, `em1` and the rest): gain at 32 threads | 2.3 to 4.7 | 2.4 to 5.3 | 3.1 to 5.6 |

The evaluation kernels themselves scale: BSIM4 and PSP103 on a million instances reach 24 to 30x at 32 threads (74 to 95% of linear), the premise of W1's "compute-bound" basis. The file has no `threads` row per worker count and no pool latency row; the scaling of section 3 comes from the batch size and the pool, which the file does not describe. The three calibrations differ by up to 1.5x in time and 3x in bandwidth across containers of one CPU model.

## 8. FIDELITY.md section 2 against the measurement

Section 2 estimated, for 16 cores without SMT, the core after the fixes W0 to W10 (and with VerA's W11), against single-threaded ngspice. The fixes are not on `main`, so the estimates themselves cannot be measured; what can be: today's core at 16 workers, the assumptions, and the estimates moved onto the owner's comparator by dividing each by OMP ngspice's measured speedup at 16 threads (r2), which assumes the estimate's ratio carries over as section 2 assumed the 2-vCPU host's did. Bold: under 3.

| Case | Estimate vs serial: core fixes; + W11 | Measured today at 16w: core ms; vs serial; vs OMP 16t | OMP 16t speedup here | Estimate vs OMP 16t: core fixes; + W11 | Evaluate 16w over 1w: measured; W1 assumed |
|---|---|---|---|---|---|
| `op_chain_100` | 2.1; 2.7 | 2.31; 1.09; 0.91 | 1.19 | **1.8**; **2.3** | 1.0; 10 |
| `op_chain_1k` | 8.1; 12.9 | 21.3; 3.31; 1.58 | 2.10 | 3.8; 6.1 | 1.2; 14 |
| `op_chain_10k` | 27; 41 | 190; 14.88; 5.24 | 2.84 | 9.5; 14.4 | 1.3; 14 |
| `tran_chain_100` | 4.2; 5.7 | 83.9; 0.63; 0.34 | 1.83 | **2.3**; 3.1 | 1.0; 10 |
| `tran_chain_1k` | 8.4; 12 | 567; 1.00; 0.44 | 2.29 | 3.7; 5.2 | 2.4; 14 |
| `tran_chain_10k` | 9.2; 12.5 | 2,772; 5.17; 1.45 | 3.57 | **2.6**; 3.5 | 8.1; 14 |
| `tran_post_200` | 3.7; 4.3 | 220; 0.65; 0.43 | 1.53 | **2.4**; **2.8** | 0.8; 10 |
| `tran_post_2k` | 13.1; 15.8 | 1,060; 3.06; 1.47 | 2.08 | 6.3; 7.6 | 3.3; 14 |
| `dc_sweep_64` | 4.3; 7.2 | 56.1; 0.34; 0.20 | 1.71 | **2.5**; 4.2 | 1.3; 10 |
| `dc_sweep_1024` | 3.4; 4.9 | 467; 0.38; 0.22 | 1.71 | **2.0**; **2.9** | 5.0; 10 |
| `ac_cs_1001` | 7; 7.8 | 0.87; 1.95; 2.60 | 0.75 | 9.3; 10.4 | 0.9; 10 |
| `ac_amp_100` | 4.1; 4.8 | 15.0; 1.57; 1.61 | 0.98 | 4.2; 4.9 | 1.0; 10 |
| `op_mesh_1k` | 7.4; 7.9 | 494; 0.37; 0.35 | 1.06 | 7.0; 7.5 | 1.8; 14 |

Which estimates and assumptions held:

- **"Ratios measured on this 2-vCPU host carry over": held, conservatively.** At 1 worker every r2 ratio is 1.0 to 1.8 times the bench host's (`op_chain_10k` 12.5 against 9.7, `tran_chain_10k` 1.42 against 0.79, `ac_cs_1001` 3.1 against 2.2): ngspice lost more speed on this host than the core did. r4's lie at 0.73 (`tran_post_2k`) to 2.2 times (`ac_amp_100`).
- **"ngspice built with OpenMP ... would shrink every transient margin": held**, by 1.5x to 3.6x at 16 threads (section 4). Moved onto OMP at 16 threads, section 2's core-fix estimates reach 3x on 7 of 13 cases; `op_chain_100`, `tran_chain_100`, `tran_chain_10k`, `tran_post_200`, `dc_sweep_64` and `dc_sweep_1024` fall to 1.8 to 2.6. With W11 added, 10 of 13; `op_chain_100` (2.3), `tran_post_200` (2.8) and `dc_sweep_1024` (2.9) stay under.
- **W1, "evaluation 14x at 1k or more instances, 10x at 100-200" on 16 cores: not held by today's pool.** Measured at 16 workers: 8.1x on `tran_chain_10k`, 3.3 to 3.5x on `tran_post_2k`, 2.4 to 2.6x on `tran_chain_1k`, 1.0x on `tran_chain_100` and on every chain operating point. The kernels alone scale 24 to 30x at 32 threads on large batches, so the basis ("compute-bound") held; the delivery did not.
- **W1's premise, "a sub-µs fork and join": not met.** 11 to 29 us at 2 to 16 workers, 58 to 85 us after a millisecond's idle (section 6). The pool needs the bounded spin W1 names, and chunks or batches large enough to carry it.
- **"12 of 13 cases reach 3x with core work alone"** was against serial ngspice; against OMP at 16 threads the same estimates give 7 of 13. Today, without the fixes, the core reaches 3x against serial on 5 cases and against OMP's best on 2.
- **`ac_cs_1001`: "yes, by trimming fixed costs, not by threads"**: already 3.1 to 3.2 today against both ngspice builds, OpenMP slowing ngspice there.

## 9. Rerun

From a host that reaches Modal (the `modal` package and a token), one command measures a commit end to end and prints these tables:

    python3 research/multicore/launch.py <commit> [run=<name>] [phases="..."] [cases="..."]

It packs the commit (`pack.sh`: the build's paths, comments and test blocks blanked by `strip.py`, the models fetched in the container and checked against `models.sha256`), uploads the chunks and scripts to the volume `mc-multicore`, builds the image from `Dockerfile`, runs `remote.sh` in one sandbox (`cpu=(32, 32)`, VM runtime, timeout 2,400 s), stops the app, copies the outputs back through `compact.py` into `runs/<run>/` and runs `report.py`. The default phases are `host prepare siblings pool calibrate machine measure`: the drivers are built on the host's own calibration. `phases="host prepare siblings pool calibrate measure"` measures the archive's drivers as r2 did. `prepare` reuses the binaries kept for the same CPU under `bin/<commit>-<cpu fingerprint>/` on the volume.

`launch.py`'s `main` strings together the steps this measurement ran one at a time; it has not itself been run end to end, as the shell here cannot reach Modal. Where it cannot (as here), the same steps go through the Modal tools: `pack.sh <commit> <dir>`; each chunk and script put with `launch.py`'s `put` and `script` in one `modal_exec_python` call each (the sha256 prefix checked before the write); the image built with `modal-image-build < Dockerfile`; the sandbox started with `start`; the outputs bundled by `compact.py`'s functions on the Modal side and read back as base64 through a tool result saved to a file (under 30,000 characters a call, so in parts); then `python3 -I report.py runs/<run> [runs/<other run>]` here.

Files: `remote.sh` (every phase in the container), `measure.py` (the runs), `pool_probe.zig`, `siblings.c` and `cores.py` (the cores), `compact.py`, `report.py`, `launch.py`, `pack.sh`, `strip.py`, `Dockerfile`, `models.sha256`; `SPEND.md` the ledger; `runs/` every container's outputs (`probe-1`, `run-1` to `run-4`; `run-2` and `run-4` complete; the full records stay on the volume).

## One evaluation shared out over all cards (24 December 2026)

**What was seen** (Ryzen 9 3950X, one L3, 4631fcd9). Without replay the evaluation of the transistors runs on one worker whatever the pool has: `logic_1k` 195 ms at one and 197 at four, `logic_100` 19.2 and 19.3. A run is cut at 8,192 outputs, 424 transistors with a kernel (VK8, "Open: the grain"), and each card is a run of its own: `logic_1k` has cards of 261, 262, 339 and 184, `logic_100` of 25, 24, 35 and 14.
An iteration of `logic_100` takes 21 us at one worker: 77% is the evaluation, four runs of some 4 us with a pool's worth of nothing between them; the matrix pull is 2.2, and every other run under 1 us. So the evaluation is what there is to share, and the rest is not.
A scan of the one constant (whole runs at four workers over today's at four; geometric means): three decks of 1,000 transistors 0.53, 0.49 and 0.47 at 2,048, 1,024 and 512 outputs; five of about 100 1.00, 0.99 and 0.85. A finer grain cannot help cards smaller than it.

**The form.** One pool run over every card that goes through its library, cut into as many pieces of like cost as there are workers, at whole vectors, and into fewer where a piece would be too small to pay for a meeting. Where it is cut moves no byte: every element is computed alone, at any width (VK1), so F6's reason for chunks that do not follow the workers does not hold here. At one worker it is today's calls.
Hand-written models, a cold start and bit-equal bypass keep their way.

**Line, committed before its code.** Whole runs, pairs, undisturbed, over today's program at as many workers:

| Decks | 1 worker | 2 workers | 4 workers |
|---|---|---|---|
| about 100 transistors: `ring_100`, `logic_100`, `sram_100`, `sampler_100`, `mesh_100` | mean at most 1.01, none over 1.02 | mean at most 0.80 | mean at most 0.65, none over 0.85 |
| 1,000 without replay: `logic_1k`, `ring_1k`, `sram_1k`, `sampler_1k`, `mesh_600` | the same | mean at most 0.70 | mean at most 0.45, none over 0.65 |
| another model: `ring_1k_bsim3`, `logic_1k_b3soifd` | the same | | mean at most 0.60 |
| guard, 15 decks as they come | mean at most 1.01, none over 1.02 | | the same |

The same bytes at 1, 2, 4, 8 and 16 workers and as today on the 102 circuits of `research/kinds`. At most 80 lines more in `src/`. One miss and it is not merged as it stands.
**Not covered:** other hosts. On a Xeon 6975P-C a second worker cost 7 to 12% on 1,000 transistors without replay (KR6).

**Result** (d473076b against 4631fcd9; [shared-evaluation.txt](logs-zen2/shared-evaluation.txt)). It misses the line in two numbers, both at four workers on 1,000 transistors without replay.

| Decks | 1 worker | 2 workers | 4 workers |
|---|---|---|---|
| about 100 | 0.996, worst 1.002 | 0.705 | 0.562, worst 0.762 |
| 1,000 without replay | 1.002, worst 1.003 | 0.653 | **0.459** (at most 0.45), worst **0.704**, `mesh_600` (at most 0.65); the other four 0.397 to 0.432 |
| another model | 0.996 | | 0.547 |
| guard, 15 decks | 0.998 to 1.002 by group, worst 1.007 | | see below |

- *The guard at four workers* read 1.005, 0.994 and 0.997 by group, with `tran_chain_1k` at 1.072 and `sram_1k` at 1.030 in seven runs, both over the line's 1.02. Two repeats of 20 runs, the old program entered twice, read 0.965 and 0.990, 0.987 and 0.980, no deck over 1.001, the old program against itself 0.995 to 1.004. I take the seven runs for scatter.
- *Why `mesh_600` cannot make it.* Its evaluation is 0.32 of its run at one worker. Cut in four without loss it would leave 0.69 of the time at four. The line asked for 0.65 without looking at that share, which stood in the region table already.
- *Bytes*: the same on 102 circuits at 1, 2, 4, 8 and 16 workers, as planned and with replay off (1,020 runs). *Lines*: 77 more in `src/`, 115 with the test.

**The three questions on small circuits** (`logic_100`, one worker, an iteration of 21 us).

1. *Meetings an iteration*: none before, with 17 to 19 pool runs, each of one chunk. Now one, for the evaluation.
2. *Work between two of them*: 16 us of evaluation, so about 4 us a worker at four, against the microsecond a meeting takes.
3. *What nobody shares out*: 5 us an iteration, of which the matrix pull 2.2, the exact factor 0.85, the solve 0.5, the bound, histories, rates and Newton's test under 0.8 each. It does not get shorter on four workers, and of `logic_100` it is now 40% of the run.

**Is one core right below some size?** Twenty circuits of 2 to 100 transistors, not in the line: 0.830 at four workers, 0.901 at two, 0.995 at one; worst 1.006, 1.020 and 1.005. The size is not a count of transistors but of vectors: a piece has to hold 24 outputs of a whole vector, and BSIM4 has 19, so two workers share from three vectors on. One card of up to 16 transistors, or two of up to 8 (`w_tank`, `snap`, `sleeper`), stays on one core, and seven transistors in four cards (`opamp_loop`) take 0.76 on four. The first form asked for 48, by arithmetic; a scan of 48, 24 and 12 over 14 circuits read 0.930, 0.844 and 0.833, with 12 costing `w_tank` 6% and `pulse_train` 9% ([shared-evaluation-first-form.txt](logs-zen2/shared-evaluation-first-form.txt)). 24 was chosen on 14 of these twenty.
With two vectors or fewer, more workers give nothing, and there one core has to get faster.
