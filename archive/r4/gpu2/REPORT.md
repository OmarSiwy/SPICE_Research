# Round 4, lane `gpu2`: ESpice itself on an A100 and an H100

ESpice was built with its CUDA backend and run on rented cards on 2026-12-19 (Modal, workspace `omarsiwy`, environment `Claude`). Labels: **measured** (ESpice's own binary on the card or its host, this session), **ESpice-measured** (its notes, RTX 4060 laptop), **ESpice-model**, **stand-in** (the `gpu` lane's CUDA C kernels), **argued**. Timings are medians of 3 unless a count is given; ranges are minimum to maximum. Every speed-up is CPU wall over GPU wall of whole processes on the same rented host with 8 cores.

## 0. Bottom line

1. **The build works.** ESpice `development` (a5364cd) with CUDA built in one attempt: 2,058 s on 16 cores with device kernels for 9 of its 88 models. By its own notes its GPU code had not run on a card since the branch was merged; it ran here, and so did `espice calibrate`, which its header calls "never run".
2. **ESpice's GPU kernels are latency-bound on datacenter cards.** The device LU of `sram_bsim4_10k` takes 11.9 to 12.1 ms a call on an A100 and 9.5 to 9.6 ms on an H100, against 8.8 ms of kernel time on the RTX 4060 laptop (ESpice-measured). The lane evaluation kernel takes 4.4 ms a tick at 8,192 lanes on an A100, against 3.7 ms a launch on the 4060 and a model prediction of 0.8 to 1.6 ms. Both scale with clock rate, not with FP64 rate or bandwidth.
3. **Transient lanes win at 8,192 points, by less than modelled:** 2.31× on an A100 and 2.58× on an H100 (model 3.1 to 4.1×); 0.74× and 0.80× at 1,024 points (model 0.55 to 0.95×); crossover near 1,560 points. Results are byte-identical to the CPU's at every size.
4. **Evaluation plus device LU does not reach the model on an A100:** `sram_bsim4_10k` 1.17× with the device LU and 1.25× with the LU left on the host (model 1.61 to 2.66×). On an H100 it is 1.61× with the device LU.
5. **Pre-layout evaluation on the card wins from about 10k transistors:** 2.62× (A100) and 2.70× (H100) on one generated 10,000-transistor deck; 0.77 to 0.87× at 1,000.
6. **One GPU thread against one core, real BSIM4: 113×** by ESpice's own definition on an A100 (120 on the 4060; the stand-in's 22× does not hold for the real model). Break-even is 141 instances for BSIM4 and 97 for PSP103.
7. **ESpice's batched refactor is one thread per lane.** On the 1k SRAM deck one call costs 130 ms at 4 lanes and 199 ms at 64, against 0.58 ms for one host refactor: lanes are nearly free in width and the call loses at every width tried.

Data behind each line: five A100 containers (four cards) and one H100 container, each with 8 cores of an unidentified cloud CPU; the decks of section 2. A deck named once is one deck.

## 1. The build

| Item | Fact (measured) |
|---|---|
| Source | `Scouren/ESpice`, branch `development`, a5364cd (the GPU work, `calibrate`, lanes and the perf notes are here; `main` has none of them). Pins: VerA 0bc0092b, Gompute 70b722db (2.0.0). Both fetched by `zig build` |
| Compiler | Zig `0.18.0-dev.349+d924f83bf` from `https://pkg.machengine.org/zig/zig-x86_64-linux-0.18.0-dev.349+d924f83bf.tar.xz` (the `+` literal: the URL-quoted form answers 404) |
| Command | `ZIG_LOCAL_CACHE_DIR=… ZIG_GLOBAL_CACHE_DIR=… zig build exe -Doptimize=ReleaseFast -Dcpu=x86_64_v3 -Dcuda-arch=sm_80 -Dhip-arch=none -j16 -p out`. This Zig's `zig build` rejects `--global-cache-dir` (found after 102 s) |
| Patch 1, build configuration | One line of `build.zig`: device kernels only for `resistor, capacitor, inductor, vsource, isource, mos1, diode, bsim4va, psp103`, plus the `lu` and `lane` roots. All 88 host models are compiled. ESpice records 41 minutes of `ptxas` for the full set |
| Patch 2, command line | Four lines of `src/main.zig`: `espice calibrate --sys-root=DIR` passes the option `calibrate.Options.sys_root`, which exists for tests. No simulator code was changed |
| Time, 16 cores | VerA compiler 374 s (one process); 88 host device objects about 18 min, with a serial tail (`bsimsoi_va` over 11 min, `bsimcmg`, `psp103_nqs`, `asmhemt`); 11 kernel images with `ptxas` inside that window; the executable 8.5 min; 2,058 s in all. A second executable with `-Dlu-instrument=true`: 584 s more |
| Images | SASS for `sm_80` embedded beside the PTX (`ptxas` and `fatbinary` from `nvidia/cuda:13.0.2-devel-ubuntu24.04`). `espice --version`: `espice 0.20.0 (VerA 0.23.0 0bc0092b…; backends: cpu, cuda)`, 194 MB |
| CPU check before any GPU time | `sram_bsim4_10k` under `--backend cpu`: n = 17,053, 529 points, 1,101 transient iterations (ESpice's notes: 17,053; 528 steps at 2.09 iterations), word line 0 to 1.14 V, bit lines 0.83 to 0.62 V. Two runs byte-identical |

What a container lacks, and `calibrate` needs: `/sys/module/nvidia/version` and `/proc/driver/nvidia/gpus/*/information` (absent under gVisor: `NoGpuDriver`), a non-empty `/etc/machine-id` (`NoMachineId`), and an existing cache root (`WriteFailed`; that one was my harness). I supplied the driver version and card UUID from `nvidia-smi` through `--sys-root`, wrote a machine id, and created the directory. A driver-side fallback (the UUID from the CUDA API) would remove the need.

## 2. Setup

- **Cards.** A100-SXM4-80GB (three cards over four containers), A100 80GB PCIe (one container), H100 80GB HBM3 (one container). Driver 620.70.10 on all. Toolkit 13.0.2 at build time; `nvidia-smi` printed no CUDA version line. On the H100 the driver compiled the PTX (no `sm_90` SASS in the binary).
- **Host.** 8 cores per GPU container (hard limit), 64 GB, `lscpu` model name `unknown`, kernel `4.19.0-gvisor`. Host speed varied by container: one core evaluates a BSIM4 instance in 0.88 to 1.04 µs on three of them and 1.53 µs on the fourth.
- **Decks.** From ESpice's generator (`tests/conformance/external/spice-bench/postlayout/gen.py` at its pinned commit ca18ac9d; hashes equal here and in the container): `chain_bsim4_1k`, `chain_bsim4_10k`, `sram_bsim4_1k`, `sram_bsim4_10k`, `logic_bsim4_1k`. Written for this lane, because ESpice's pre-layout BSIM4 chains and its lane decks are outside its tree: `prechain_bsim4_1k` and `_10k` (10 and 100 parallel 50-stage inverter chains, 2 fF a stage, no extracted R or C, the generator's BSIM4 cards), `lane_tran_N` (26 devices: a 12-inverter BSIM4 chain and two sources; N `.step` rows of NMOS width; `.tran 5p 1n`), `sramlane1k_W` (the 1k SRAM deck with W `.step` rows of supply and `.tran 2p 200p`).
- **A property of these cards.** An inverter with the generator's BSIM4 cards has a stage delay near 110 ps (measured, CPU), so in every chain deck only the first stages switch. The decks are evaluation-bound all the same: every instance is evaluated every iteration.
- **Run line.** `espice --backend X --format=binary -b -r out.raw deck.sp`, as `tools/gpu_phases.py` runs it. Phase splits: `--timing-in-depth` and `ESPICE_GPU_STATS=1`; `ESPICE_GPU_STATS=phases` for lanes (direct launches with waits, which changes timing). ESpice's CUPTI tracer is not in the tree, so there are no per-kernel traces.

## 3. Calibration rows (`espice calibrate --compile-all`)

Four runs on A100s (walls 19.0, 19.1, 19.6 and 27.6 s; plan: under 60 s) and one on the H100 (93.6 s, 64 s of it JIT).

| Row | A100, range of 4 runs | H100 | ESpice value or model | Stand-in | Verdict |
|---|---|---|---|---|---|
| Driver start per process; in process | 194–323; 134–242 ms | 370; 275 ms | 220–311 ms; 128–145 (4060) | 152–252 ms | confirmed |
| Empty launch and sync | 5.5–9.5 µs | 7.5 µs | 7.6 µs (4.8–15); plan 2–8 | 7.1–8.0 with a spinning sync | confirmed |
| Bus up; down; latency | 24.5–26.9; 24.1–26.3 GB/s; 5.5–9.8 µs on three containers. 12.3; 13.2 on the fourth | 55.6; 54.6 GB/s; 7.9 µs | 25 GB/s (model) | 26; 55 | confirmed; one host at half rate |
| Device-to-device copy, 64 MiB | 721–749 GB/s | 1,237 GB/s | 100 GB/s in the 4060 file | 0.83 and 1.48 TB/s copied | new row; agrees with the stand-in within 15% |
| FP64:FP32 | 1:2, read from the device table | 1:2 | 1:2 | 1:1.99 measured | not measured: `calibrate` does not time it |
| Fixed cost of one evaluation (`eval_fixed_us`) | 24 µs in the file; 17–27 across runs | 24–25 µs | 40 µs (4060) | 53 µs | **corrected: 24 µs** |
| Slowdown, one GPU thread against one core (file constant) | 113 | not obtained | 120 (4060); plan about 170 | 22 | **confirmed at 113; 170 and 22 refuted** |
| Concurrency (file constant) | 4,925 | not obtained | 1,000 (4060) | none | new |
| First load of an image | 0–9 ms (SASS embedded) | BSIM4 14.5 s, PSP103 49.5 s, mos1 1.2 s (PTX) | 15 s, 35 s (4060) | none | confirmed; gone when SASS is embedded |

Device and host microseconds per evaluation, from the calibration file of one A100-SXM4 run (`raw/machine_a100_sxm4.tsv`):

| Model | Device at 1; 64; 1,024; 16,384 instances | Host, one core | Break-even against one core | Host over device at 16,384 |
|---|---|---|---|---|
| bsim4va | 106; 123; 125; 357 | 0.91; 55.8; 901; 14,496 | 141 instances | 40.6× |
| psp103 | 136; 147; 162; 480 | 1.54; 96.7; 1,561; 25,333 | 97 | 52.8× |
| mos1 | 25; 33; 36; 108 | 0.07; 4.3; 67; 1,098 | about 520 | 10.1× |
| diode | 33; 33; 44; 113 | 0.05; 2.8; 41; 673 | about 1,080 | 6.0× |
| resistor, capacitor | 25; 25; 36–38; 111–1,065 | 0.007; 0.2–0.3; 3.6–3.7; 59–60 | never | 0.06–0.53× |

Across the four A100 runs BSIM4 reads 106–109 µs at 1 instance and 346–402 µs at 16,384; the host 14.4–25.1 ms at 16,384. ESpice's 8 host lanes gain 5.1 to 6.3× on BSIM4, so against 8 cores the card wins from roughly 800 instances. On the H100: BSIM4 90 and 275 µs, PSP103 115 and 358 µs (1 and 16,384; the 64 and 1,024 rows were not captured). Verdicts: the plan's "break-even near 100 to 200 instances" is confirmed; the stand-in's 29 to 44 is corrected to 141 (BSIM4) and 97 (PSP103).

LU rows (generated grid Laplacians; one refactor and both solves, µs):

| n; F (pairs) | Device, A100 (4 runs) | Device, H100 | Host, 1 lane | Host, 8 lanes | Card over 8 lanes |
|---|---|---|---|---|---|
| 2,304; 0.88M | 1,633–2,036 | 1,435 | 664–1,040 | 587–1,023 | 0.3–0.5× |
| 25,600; 55.0M | 12,805–15,393 | 10,098 | 35,507–52,507 | 14,260–21,216 | 1.0–1.6× |
| 4,096; 59.0M | 6,948–8,323 | 5,305 | 34,716–49,679 | 7,401–12,420 | 1.1–1.8× |
| 21,952; 3,132M | 98,203–102,567 | 53,352 | 1.85–2.65 s | 391–556 ms | 3.8–5.6× (H100 9.4×) |

ESpice's admission bar (F of at least 50M pairs at n of at least 10k, or F/n of at least 500 with F of at least 5M) sits where the card equals 8 host lanes on an A100: confirmed as a break-even, not as a win. Table build: 1.8 ns per pair in the file (14 ns in the 4060 file).

## 4. Decks under `cuda` and `cpu` on the same host

| Deck (n; transistors) | Card | GPU wall s | CPU wall s, 8 cores | CPU/GPU | ESpice-model for an A100 | Verdict |
|---|---|---|---|---|---|---|
| `prechain_bsim4_1k` (505; 1,000) | A100 | 0.719 [0.710–1.064] | 0.616 [0.561–0.702] | 0.86 | evaluation class 0.86–1.65 | in range; loses |
| | H100 | 0.793 [0.790–0.815] | 0.607 | 0.77 | | loses |
| `chain_bsim4_1k` (4,521; 1,000) | A100 | 1.469 [1.433–1.665] | 1.276 [1.252–1.300] | 0.87 | same class | loses |
| `sram_bsim4_1k` (1,741; 1,032) | A100 | 1.454 [1.410–1.732] | 1.916 [1.689–1.974] | 1.32 | 0.99–1.11 (band 0.76–1.45) | inside the band |
| | H100 | 1.600 [1.529–1.614] | 1.429 [1.408–1.456] | 0.89 | | loses on this host |
| `logic_bsim4_1k` (3,967; 1,084) | A100, slow host | 4.955 [4.120–5.022] | 6.166 [6.001–6.192] | 1.24 | 1.00–1.12 (0.77–1.46) | inside the band |
| `prechain_bsim4_10k` (5,005; 10,000) | A100 | 1.768 [1.697–2.190] | 4.633 (2 runs) | **2.62** | class 0.86–1.65 (band to 2.15) | **corrected: above the class** |
| | H100 | 1.839 [1.766–1.857] | 4.963 (2 runs) | **2.70** | | same |
| `chain_bsim4_10k` (44,925; 10,000) | A100 | 4.299 [4.192–5.253] | 6.278 (2 runs) | 1.46 | class 0.86–1.65 | in range |
| `sram_bsim4_10k`, device LU (17,053; 10,216) | A100 | 15.20 [15.18–15.83] | 17.75 (1 run; 18.8 with timing) | **1.17** | 1.61–2.66 (band 1.24–3.45) | **corrected: below the band** |
| | H100 | 12.73 (2 runs) | 20.51 (1 run) | 1.61 | 1.92–2.84 | below the range |
| `sram_bsim4_10k`, host LU (`ESPICE_GPU_LU=0`) | A100 | 14.26 (2 runs) | 17.75 | 1.25 | 1.37–1.45 (1.05–1.88) | inside the band |
| | H100 | 15.37 (1 run) | 20.51 | 1.33 | | |

**Phase split.** `prechain_bsim4_10k`, transient Newton, A100: on the CPU evaluation is 3,689 ms of 4,766 ms; on the card the whole loop is 602 ms (factor 112, solve 58, waits 420). Each evaluation costs 18 µs to enqueue and 74 µs of waiting; each limit pass 352 µs (1,560 of them). Driver start adds 0.22 s to every GPU process. `sram_bsim4_10k`, A100: on the CPU factor is 11,642 ms and solve 999 ms of 17.1 s (10.6 and 0.9 ms an iteration on 8 lanes); on the card the device LU takes 12,920 ms for 1,101 calls (11.7 ms a call), so the card's LU is slower than the 8-lane host's and the deck gains only what evaluation saves.

**Same answer.** Single-circuit decks: `cuda` and `cpu` raw files differ, same number of points, largest difference 6.4e-15 to 9.1e-15 V over the saved columns (11 pairs). Lane decks: `cuda` and `cpu` raw files are **byte-identical** at 1,024, 2,048, 4,096, 8,192 and 16,384 points on the A100 and at 1,024 and 8,192 on the H100 (5.7 to 90.8 MB). Every repeated `cuda` pair and every repeated `cpu` pair is byte-identical. ESpice claims tolerance for single circuits and identity for lanes; both hold.

## 5. Transient lanes and the BSIM4 lane kernel

`lane_tran_N`, A100-SXM4, first container:

| Points | GPU wall s | CPU wall s | CPU/GPU | Lanes on the device | Evaluation per tick, ms | LU; gates; state per tick, ms |
|---|---|---|---|---|---|---|
| 1,024 | 2.554 [2.513–2.864] | 1.889 (2) | 0.74 | 1,020 | 2.49 | 0.10; 0.04; 0.04 |
| 2,048 | 3.134 (2) | 3.739 (1) | 1.19 | 2,040 | 2.54 | 0.11; 0.06; 0.05 |
| 4,096 | 4.194 (2) | 7.491 (1) | 1.79 | 4,079 | 2.96 | 0.11; 0.08; 0.07 |
| 8,192 | 6.612 [6.483–6.701] | 15.30 (2) | **2.31** | 8,158 | 4.38–4.40 (2 runs) | 0.11–0.13; 0.11–0.12; 0.12–0.13 |
| 16,384, slower host | 16.05 (2) | 56.2 (1) | 3.50 | 16,315 | 5.25 | 0.13; 0.19; 0.26 |

H100: 1,024 points 2.378 s [2.338–5.912; the first run compiles the lane images] against 1.910, 0.80×; 8,192 points 5.909 s [5.856–6.135] against 15.27, **2.58×**. Evaluation per tick 2.08 and 3.18 ms.

- **Fit** (A100, four sizes): GPU 1.95 s + 0.565 ms a point; CPU 1.87 ms a point. Crossover at 1,560 points; 2,310 with ESpice's 1.3 margin. ESpice-measured on the 4060, its own deck: 2.54 s + 0.844 ms against 1.78 ms, crossover 2,700 (4,800). ESpice's estimate for an A100, 1,000 to 1,900: **confirmed**. Its estimate that the card divides the slope by 3.7: **corrected to 1.5** (two different 26-device decks, so this ratio is loose).
- **Where 6.6 s goes at 8,192 points:** device ticks 3.2 s (576 ticks; evaluation 79% of it), host materialization 1.16–1.26 s, host setup 0.84–0.88 s, the rest process start and output. At 16,384 points materialization is 4.8 s and setup 3.1 s on the slower host: the host share grows faster than the lane count.
- **`arp_leval_bsim4va`.** ESpice-model: 0.8 to 1.6 ms at 8,192 points on an A100, 2.6 ms if a dependent instruction costs 8 cycles. Measured, evaluation stage per tick in phase mode: 4.4 ms on the A100 and 3.2 ms on the H100. **Corrected**, by 2.7 to 5.5× against the range. The floor at 1,020 lanes is 2.49 ms (A100) and 2.08 ms (H100) against 1.65 ms a launch at 1,024 points on the 4060 (ESpice-measured): the kernel gives each lane one thread, which walks the lane's 24 BSIM4 instances in turn (`src/device/lane_kernels.zig`: "thread l is lane l"), about 104 µs each, which is the single-instance figure of section 3. It is bound by one thread's instruction chain and follows the clock (4060 2.04 GHz, H100 1.98, A100 1.41).

## 6. The device LU, single call and batched

Device-LU bench of the instrumented binary (`ESPICE_GPU_LU=1 ESPICE_GPU_LU_BENCH=24`), medians of 24 samples, two queries each, µs:

| Deck (n; F; head chain L+U) | Card | Device refactor | Device solves | Device call, wall | Host refactor; solve, one thread |
|---|---|---|---|---|---|
| `sram_bsim4_1k` (1,741; 0.78M; 169+162) | A100 PCIe | 653–672 | 551–560 | 1,250–1,266 | 582–584; 41–42 |
| `logic_bsim4_1k` (3,967; 1.77M; 251+175) | A100 PCIe | 910–943 | 989–1,008 | 1,964–1,993 | 1,354–1,419; 99–104 |
| `prechain_bsim4_10k` (5,005; 25,105; 4,988+5,202) | A100 PCIe | 1,020–1,285 | 5,048–5,443 | 6,141–6,787 | 106–109; 59–63 |
| `sram_bsim4_10k` (17,053; 40.06M; 956+984) | A100 PCIe | 7,178–7,420 | 4,452–4,519 | 11,882–12,060 | 25,480–25,483; 851–992 |
| | H100 | 5,677–5,882 | 3,551–3,593 | 9,454–9,644 | 29,842–30,576; 1,154–1,265 |

| Claim | ESpice-model | Stand-in | Measured | Verdict |
|---|---|---|---|---|
| Device-LU floor per call | 1.3–1.5 ms whatever the size | none | 1.25–1.27 ms (1k SRAM), 1.96–1.99 (1k logic), 1.4–2.0 (grid, n = 2,304) | **confirmed** as a floor of 1.3 to 2.0 ms |
| The floor does not depend on size | same | a level costs 16–57 µs | a matrix with 25,105 pairs and chains of 5,000 columns costs 6.1–6.8 ms | **refuted for chain-shaped matrices**: 0.50–0.53 µs a chain step in the solves, 0.20–0.26 µs in the refactor |
| Chain step of the thick refactor | 0.85–1.23 µs | 0.10–0.15 µs a dependent pair | refactor time over ESpice's 3,617 chain steps: 1.98–2.05 µs (A100), 1.57–1.63 (H100); 1.40 on the 4060 | **corrected**; slower than the 4060 by the clock ratio |
| Single device call on `sram_bsim4_10k` | 2.6–3.7 ms (round 3's chain model) | 127–162 ms (a level-scheduled replica) | 11.9–12.1 ms (A100), 9.5–9.6 ms (H100); kernels 8.8 ms on the 4060 | **corrected** in both directions |
| Card against host on that call | wins | loses | A100: 2.2× one host thread, 0.96× the 8-lane host (11.5 ms, from the deck run on another A100 container). H100: 3.3× one thread, 1.46× its 8-lane host (14.0 ms) | undecided on an A100, a small win on an H100 |

**Batched refactor (measurement 4).** ESpice exposes it only inside transient lanes, where each lane replays the whole factorization on one thread. `sramlane1k_W`, A100 PCIe, phase mode, 215 or 216 ticks:

| Rows W | LU per tick | Per lane | Per pair and lane | GPU wall s | CPU wall s | CPU/GPU |
|---|---|---|---|---|---|---|
| 1 | scalar path, no lanes | | | 0.74 | 0.36 | 0.49 |
| 4 | 130.5 ms | 32.6 ms | 41.7 ns | 30.4 | 0.56 | 0.019 |
| 16 | 184.3 ms | 11.5 ms | 14.7 ns | 43.2 | 1.29 | 0.030 |
| 64 | 199.4 ms | 3.1 ms | 3.98 ns | 49.0 | not run | |
| 256 | not split (phase run cut) | about 1 ms, from the wall | about 1.3 ns | 58.9 | not run | |

- One host refactor of this matrix is 0.58 ms, so the lane LU is 225 to 340 times slower per call and still 1.6 times slower per lane at 256 rows. A `.step` sweep of a 1k post-layout circuit must stay on the host; ESpice's `--backend cuda` lanes it regardless.
- 64 lanes cost 1.53 times the 4-lane call (ESpice-model for `sram_bsim4_10k`: 2.0 to 3.3 single calls; knee at 20 to 61 lanes). No knee appears up to 256: the call is latency-bound, 0.17 µs a pair at 4 lanes and 0.25 µs at 64, which matches the stand-in's 0.10 to 0.15 and 0.22 to 0.26 µs. The stand-in's rule, time = max(single call, W × F × price), gives 130 ms here against 199 ms measured at 64 lanes. **Verdict: the free-lane count is set by the single call, as the stand-in said; the model's knee is not confirmed and not refuted, because ESpice has no batched refactor fast enough to reach it.**
- The 10k SRAM sweep was not run: at 0.17 µs a pair one tick would take about 6.7 s (argued from the row above).
- On the 26-device lane deck the same kernel costs 0.10 to 0.13 ms a tick at 1,020 to 16,315 lanes.

## 7. What this changes

1. **Depth binds on H2, and ESpice's kernels show it.** The model moved 37% of kernel time to a different ceiling on an A100 (round 3) and still predicted gains; the measured LU and lane kernels sit on the chain term and are slower on an A100 than on a 4060. A core that wants H2 to pay must shorten chains (supernode panels, inverted blocks, lanes of one nonzero adjacent, instances spread over threads inside a lane), not add FP64.
2. **The lane kernel wastes the card.** One thread per lane over 24 instances leaves an A100 with 8,158 busy threads. Evaluating instances in parallel inside a lane would cut the 2.5 ms floor toward the 0.1 ms of one instance (argued from sections 3 and 5).
3. **Host work is half the lane wall** at 8,192 points and more at 16,384. Materializing and setting up lanes on one thread caps the gain near 3.5×.
4. **Placement constants from this session:** evaluate on the card from 141 BSIM4 or 97 PSP103 instances against one core, about 800 against 8 lanes; a device LU call has a 1.3 to 2.0 ms floor plus 0.5 µs a chain step; lane sweeps go to the card from about 1,600 points on a 26-device circuit, and never when the lane's own factor is large.

## 8. Not measured, and why

- The 15 recorded decks not run: the PSP103 decks, `logic_bsim4_10k` (58 s on the laptop), `ring`, `pinv2000`, `chain4k` (cut by my script's budget), and the OP, AC, PSS and HB lane decks, which are outside ESpice's tree.
- ESpice's recorded lane decks themselves: mine has the same device count and model, not the same netlist.
- Per-kernel traces: the CUPTI tracer of ESpice's A100 study is not in the tree. Hardware counters were not tried.
- Measurement 6 (growth test, two-block hand-off, barrier steps) and measurement 10 (two cards): no entry point without writing kernels.
- FP64 ratio, stream and in-cache copy rates: `calibrate` does not time them; the stand-in lane's figures stand.
- The 64- and 1,024-instance rows on the H100, and any consumer card.
- Kernels for the other 79 models, and the full-set build time.
- The spread between hosts: CPU walls differ by up to 1.45× between containers, so each ratio is one host's.

## Experiments

| Script | What it does | Key numbers | Run time |
|---|---|---|---|
| `modal/build.sh` | Fetches Zig and ESpice in a Modal CPU sandbox, applies the two patches, builds, keeps the log and a tar of the Zig caches on the volume | 2,058 s and 584 s on 16 cores | 52.9 min of sandbox in all |
| `modal/measure.py` (`modal/patch1.py` to `patch4.py` are its edits in order) | Generates the decks; runs `espice calibrate`, deck pairs, lane decks, the LU bench; compares raw files; prints JSON lines | sections 3 to 6 | A100 1,025 s over five calls; H100 309 s in one call |
| `summ.py`, `derive.py` | Tables and fits from `raw/*.log` | lane fit, per-tick and per-pair figures | under 1 s, local |

Raw data: `raw/a100_1.log` to `raw/a100_5.log`, `raw/h100_1.log`, `raw/machine_a100_sxm4.tsv` (the calibration file), `raw/build_logs.txt`; the two scripts' output is in `raw/summary.txt` and `raw/derived.txt`. Decks generated locally for inspection: `decks/`. Ledger: `SPEND.md`.

## Sources

Opened this session:
- ESpice `development` (local worktree, read only): `build.zig`, `build.zig.zon`, `src/main.zig`, `src/espice/calibrate.zig`, `src/analysis/gpu/calibrate.zig`, `src/analysis/machine.zig`, `src/analysis/gpu/lu_bench.zig`, `src/solver/lane_device.zig` (header), `src/device/lane_kernels.zig` (header and the lane evaluation kernel), `docs/using/gpu.md`, `docs/perf_research/02-baseline.md`, `05-levers-gpu.md`, `08-placement.md`, `13-implementation.md`, `15-design-sweeps.md`, `19-environment.md` (parts), `docs/performance/gpu-phases.tsv`, `tools/gpu_phases.py`, `tools/gpu_devices.json`, `TODO.md` section 0, `handoff/README.md`; branch `dev/integration`: `placement.tsv`, `placement.machine.tsv`.
- `OpenFAT/VAMS-Conformance-Suite` at ca18ac9d: `external/spice-bench/postlayout/gen.py`, `tests/netlist/stress`, `mc`, `variants` (cloned to `ext/conf`).
- Gompute (local clone): `build.zig` (kernel emission, SASS rule).
- `/home/claude/work/r3/hardware/REPORT.md` sections 0 to 3 and `h1_output.txt`; `/home/claude/work/r4/gpu/REPORT.md` (parts), `DELTA.md`, `SPEND.md`; the brief, sections 2.5 and 2.6.
- Modal documentation: sandboxes and volumes (background commits, `sync`), restricted functions.

Not verified: the host CPU model (hidden by the sandbox); whether the two A100 variants differ (one PCIe container only); the cause of the half-rate bus on one container.
