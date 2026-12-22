# Round 3, agent `hardware`: GPU claims without a GPU, and platform breadth

No GPU ran. Labels: **measured here** (my script on ESpice's recorded data: arithmetic, not a GPU run), **published** (source opened this session), **ESpice-measured**, **ESpice-model**, **argued**, **unverified**. Vendor statements are marked *vendor claim*.

## 0. Bottom line

1. The hardware facts in the brief hold. FP64:FP32 is 64 on consumer NVIDIA cards and 2 on A100, H200 and B200; launch latency is 2 to 5 µs; HBM rates are as quoted. Confidence high.
2. "On H2, depth and bytes cost, flops are nearly free" holds by datasheet arithmetic alone: an axpy-form factor does 0.25 flop per byte, and the balance point is 2.4 flop/B on an A100, 5.1 on an H100, 3.5 on an H200, 2.3 on a B200. Two independent papers measured the same thing. Confidence high.
3. **"55 to 263 lanes ride one chain" is wrong as a free-lane count.** It is the FP64-pipe count. ESpice's own row says throughput ends at the L2, and the lane-major value array leaves the A100's L2 at 2 to 5 lanes. By memory the count is about 4 to 13 lanes (logic deck) and 20 to 61 (sram deck). Confidence in the brief's figure: low.
4. **B6 loses most of its claimed gain** under that correction: 7 to 57x becomes 0.8 to 12x. Its own kill line (a 64-lane batch above 4x one lane) is met or nearly met by the model. Demote B6 from conditional winner to hook.
5. ESpice's model is sound in structure, but its 30% held-out error was measured on the card where the model was fitted. On an A100, 37% of counted kernel time changes its binding term. Inside the 30% band, 11 of 20 recorded decks change verdict. Only these survive: the four host-bound lane families lose, 1,024-point transient lanes lose, 8,192-point transient lanes win, `logic_psp103_10k` with device LU wins.
6. Nine of the 20 decks are decided without any card number: the GPU path's own host seconds exceed the CPU wall divided by 1.3.
7. A 64-core AVX-512 server changes two cells (pre-layout sweeps on H1 and H2). Apple and Intel GPUs are out. AMD Instinct is a plausible H2 card; AMD consumer FP64 is unknown.

## 1. Claims audit

Each row: source, independent evidence, roofline, confidence, the settling measurement.

### 1.1 FP64-to-FP32 ratio per card class

- **Source.** Brief 2.2, 2.3, 2.5; `tools/gpu_devices.json`.
- **Evidence.** ESpice-measured on the 4060: DFMA 207 GFLOP/s against FFMA 12.55 TFLOP/s, ratio 60.6. Published: Wikipedia's RTX 40 table gives 11.24 against 0.176 TFLOPS for the desktop 4060 and 73.07 against 1.142 for the 4090, both 64. Published: Ozaki, Uchino and Imamura report emulated FP64 products at 7.4 to 9.8 TFLOPS on a 4090, above native, which only makes sense if native sits near 1 TFLOPS. Published datasheets: A100 80 GB 9.7 / 19.5 TFLOPS; H200 SXM 34 / 67, NVL 30 / 60; B200 45 / 90 at 1,200 W and 37 / 75 in HGX (Lockwood's page, citing NVIDIA's brief).
- **Confidence: high.** Settles it: the DFMA and FFMA microbenchmark (`a100/ubench`), one minute.
- **Corrections.** The A100 80 GB PCIe card, the one usually rented, lists 1,935 GB/s, not 2,039 (SXM). The H200 has the H100's FP64 rate and 1.43x its bandwidth (4.8 TB/s), so the FP64 ratio alone does not rank DC cards; the machine file needs the HBM rate.

### 1.2 "A GPU thread runs one instance about 120x slower than a CPU core"

- **Source.** `docs/using/gpu.md:54`; the price's `slowdown` constant.
- **Evidence.** Published: Jia et al. measured Volta's dependent-issue latency at 4 cycles for single-precision add, multiply and FMA, 8 cycles for double, 28 cycles for an L1 hit, 19 for shared memory. A GPU thread has no out-of-order window. Published: Gulati et al. (2009) moved BSIM3 evaluation to a GPU and reached 30 to 40x only at 1M to 2M evaluations in single precision; whole-simulation gain was 1.35 to 3.07x and settled near 1,000 transistors.
- **Roofline (script C).** A 5 GHz core at 3 instructions per cycle on 4 AVX2 lanes is 60 G operations/s; a 4060 thread at f/4 is 0.51 G: 118x. The range over plausible assumptions is 20 to 157x. An A100 thread is 1.45x slower than a 4060 thread (1.41 against 2.04 GHz).
- **Confidence: medium-high** for 50 to 200x; **medium** for 120 exactly (one machine, one model family). Settles it: device and host µs at 1, 64, 1,024, 16,384 instances (ESpice `calibrate` model rows).

### 1.3 Fixed costs

| Cost | Independent evidence | Confidence | Settles it |
|---|---|---|---|
| Launch about 5 µs (Gompute 4.8 with sync, 1.5 per extra queued; ESpice 7.6) | Published: NVIDIA forum thread, users measured 1.8 to 3.1 µs for a null kernel on A40, 1080 Ti and 2080 Ti; about 3.1 µs unsynchronised and about 50 µs with a blocking sync after every launch; about 5 µs is the figure commonly quoted there. Rennich: 4 to 15 µs (ESpice read it) | **high** | empty launch, spin and blocking sync |
| 40 µs per evaluation round trip | Argued: 8 to 10 launches at 3 to 8 µs plus two small copies and a wait | **medium-high** | `eval_fixed_us` |
| 1.3 to 1.5 ms per device LU call | Script D rebuilds one chain step from Jia's cycle counts: 0.63 to 1.13 µs against ESpice's fitted 0.85 µs. No independent timing of this kernel exists. GLU3.0 pays about 132 µs per level (ESpice read it) | **medium** | ESpice's M0 triple |
| Driver start 220 to 311 ms | Two timings on the same laptop; nothing independent opened | **medium** | `start_ms`, seven child processes |
| Bus 11 to 13 GB/s | Datasheet: PCIe 4.0 x8 is 15.75 GB/s raw, so 80%. A100 lists PCIe Gen4, H200 Gen5 | **high** | pinned copies 4 KiB to 64 MiB |
| First JIT 15 s to 1,001 s | ESpice-measured only | **low** off that machine | image load on the card |

### 1.4 Device-LU admission bars (n >= 10k and F >= 50M, or F/n >= 500 with F >= 5M)

- **Evidence.** Published: Chen et al. (TPDS 2015) found a GPU refactor about equal to 10 NICSLU threads and 0.78x of 16; the gain over KLU grows with flops per factor nonzero; triangular solves stayed on the host, which was 3.16x faster. Published: Świrydowicz et al. measured factorization about 3.4x faster than MA57 on a V100 with solves about 40% slower, 1.05 to 1.4x overall; 1.8 to 2.4x on an MI250X. *Vendor claim* (Cadence): one GPU adds 1.9x, 3.2x and 5x by accuracy mode over a 16-thread run, up to 8x in some cases, most reliably on large post-layout decks. *Vendor claim* (Synopsys): about 3x on the transient and 2x overall with 4 GPUs beside 32 CPUs on a 200M-device PLL that is over 95% RC.
- **Roofline (script F).** With the chain model, break-even F at 3,000 chain steps is 12M to 25M pairs against one host thread and 49M to 136M against a host at 3.5x threading. The 50M bar is inside that range.
- **Confidence: high** that a bar of this shape exists between 10M and 150M pairs; **medium** for the constants (a fit to one laptop; ESpice says they rise after its host supernode lever). Settles it: one forced device call (refactor and both solves) on the four `lu` rows and three 10k decks, against the host at 1, 8 and 16 threads.

### 1.5 Placement crossovers on the 4060

ESpice-measured, medians of three; **high** as a measurement, **low** as a transferable number. Independent shape: Gulati's gain settles near 1,000 transistors; the Kokkos batched solvers were demonstrated at 20,000 systems; Ginkgo's batched solvers cut XGC's linear-solve time by about 70 to 85% on A100, MI250X and Intel Max nodes. Lanes win only with thousands of systems and by single digits. Settles it: `tran_1024` to `tran_8192` on the card.

### 1.6 "On H2 flops are nearly free; depth and bytes cost"

- **Evidence.** Published: Chen 2015 names peak memory bandwidth as the bottleneck, and the K20x, with about 6x the GTX580's double-precision peak, ran no faster (51 and 54 GB/s achieved). Published: Świrydowicz, where the MI250X is only 20 to 40% faster than a V100 and the solves bound the result.
- **Roofline (script B).** Axpy form is 0.25 flop/B. Balance points from datasheets: A100 2.38, H100 5.07, H200 3.54, B200 2.31 flop/B on HBM. Own-factor arithmetic therefore runs 9.5x (A100) to 20x (H100) under the pipe.
- **Confidence: high.** Settles it: `ncu` on `arp_lu_refactor16` (FP64-pipe share, DRAM bytes, L2 bytes).
- **Caveat.** It is not true of device evaluation, where FP64 is still 23 of 60 µs on an A100 (ESpice-model).

### 1.7 "55 to 263 lanes ride one chain"

- **Source.** ESpice M4: `W = t_step * 2.425e12 / (F / S_r)` at a 1.2 µs step. Script B reproduces 55.3 and 262.7; at the fitted 0.85 µs step it is 39 and 186.
- **Problem.** That is the count at which FP64 work equals chain time. The same ESpice row says the lanes end L2-bound at 1.78 ps per pair, 4.3x under the pipe: 9 to 13 and 43 to 61 lanes. And the L2 estimate applies only while the values are L2-resident. Lane-major values are 13.7 MB (logic) and 6.7 MB (sram) per lane against a 40 MB L2: 2 and 5 lanes for the whole array, 8 and 20 for the dense trunk alone. Past that the rate is HBM's, 3.92 ps per pair: 4 to 6 and 20 to 28 lanes.
- **Independent evidence.** Rennich's batched 16x16 products reached 34 Gflops on a K40 (ESpice read it), a few percent of that card's pipe. The Kokkos sparse batched solver runs at 0.51 of the dense batched cuSOLVER rate. Nothing published shows batching alone reaching the FP64 pipe on sparse data.
- **Confidence: low** in 55 to 263; **medium** in "4 to 13 and 20 to 61" (argued, and it inherits the unmeasured L2 rate). On an H100 the pipe count rises to 194 to 921 but the HBM count only to 7 to 45, because the H100 has 3.5x the FP64 and 1.64x the bandwidth. Round 2's script scaled own-factor lanes by 3.5.
- Settles it: one batched refactor at W = 1, 4, 16, 64, 256 on `sram_bsim4_10k`; the knee is the count.

### 1.8 A100 predictions: lanes 3.1 to 4.1x at 8,192 points, evaluation plus LU 1.5 to 4.5x

- **Measured here.** My re-implementation reproduces every class range in the brief: 0.86 to 1.65 (evaluation), 1.48 to 4.47 (evaluation and LU), 3.12 to 4.08 and 0.55 to 0.95 (transient lanes), 0.27 to 0.40 (other lanes).
- **Independent band.** Ginkgo 3 to 7x on the solve; Cadence 1.9 to 5x (*vendor claim*); Synopsys about 3x (*vendor claim*); Świrydowicz 1.05 to 2.4x. Low single digits everywhere.
- **Confidence.** `tran_8192` wins: **high** (2.4 to 5.3x across the error band, 2.2 to 3.2x with doubled chain latency, ceiling 6.0x). The figure 3.1 to 4.1: **medium**. Evaluation plus LU 1.5 to 4.5: **low-medium**; one deck of three is decided (section 2).

### 1.9 OP, AC, PSS and HB lanes lose because the host binds

Measured here from ESpice-measured host seconds: CPU wall over the GPU path's host seconds is 0.30, 0.30, 0.49 and 0.27. No card can lift a ratio above that. **Confidence: high**, and no GPU measurement is needed. It is a property of ESpice's lane groups (its lever G1 is not landed), not of the analyses: the new core must fan per-lane host work over the pool, or it inherits the loss.

### 1.10 The model numbers behind B2, B4 and B6

- **B2.** The 46x smaller per-lane work is a count and stands. "The shared mesh solve is the FP64-bound shape" does not follow. Script E: a multi-right-hand-side solve loads one per-lane value per pair whatever W is, so it stays at 0.25 flop/B. It passes the A100's L2 balance point only with supernode panels of 9 to 16 columns, and never passes the HBM point below about 32. **Direction medium, magnitude low.**
- **B4.** The 27x per sample on H2 survives, because the baseline is memory-bound too: 22x to 36x with L2 or HBM rates on both sides (argued). The absolute pass time is optimistic by at least 2.4x: it prices the residual pass at the pipe, and ESpice's model puts evaluation at 5.6 ns per instance against 2.3. What fills the card in B4 is the residual pass over instances times lanes, not the solve. **Ratio medium, absolute low.**
- **B6.** Script G, A100, complex values, memory-bound lanes: a batched call costs 8.9 to 19.7 single calls, not 2. Linear windows: 1.3 to 2.7x (logic) and 5.8 to 12x (sram), where round 2 had 11.9 and 57. Mild nonlinearity: 0.8 to 1.6x and 3.6 to 7.4x. A 64-lane real batch on sram costs 2.0 to 3.3 single calls; doubled for complex that is 4 to 6.6, at or past B6's kill line. **Confidence in 7 to 57x: low.** B6 needs destination-supernode chunks (ESpice G2) first, so that one loaded value feeds several pairs.

### 1.11 Exact-product (Ozaki) ratios by generation

- **Published.** NVIDIA's cuBLAS post: FP64 emulation beats native by up to 2.3x on GB200 and up to 13x on RTX PRO 6000 Blackwell Server Edition, only on moderate and large shapes; it names Blackwell INT8 tensor cores and does not mention Hopper. **Round 2 quoted 23x for that card; this session's reading is 13x. Re-open before quoting either.** Ozaki-II abstract: 7.4 to 9.8 TFLOPS on an RTX 4090, 56.6 to 80.2 on a GH200.
- **Roofline.** 4090: 7.4 to 9.8 over a 1.29 TFLOPS nominal pipe is 5.7 to 7.6x, and 12 to 16x over the 0.62 measured native rate round 2 read. GH200: 56.6 to 80.2 over 34 nominal is 1.7 to 2.4x of peak. At 15 to 20 INT8 products per f64 product, an H200's dense INT8 rate (half of the 3,958 "with sparsity" figure) caps emulation near 3.3x native; a B200 near 6 to 7x.
- **Confidence: high** for consumer cards (two groups and a roofline); **medium** for Hopper (one group, GH200 as proxy); Blackwell figures are *vendor claims*. The 4060's INT8 rate is still unpublished. B3 stays a hook. Settles it: native against emulated DGEMM at n = 1k to 16k.

### 1.12 HIP has never run on AMD hardware

Measured here: Gompute's changelog says so, and both Gompute trees hold only `cuda.zig` and `hip.zig`. **High**, as a statement about the project. Consequences in 4.2.

## 2. ESpice's model

**Structure.** Per kernel, the largest of four ceilings (FP64 pipe, warp issue, bytes through L2 or DRAM, one warp's instruction chain) plus a 1 µs floor; an efficiency fitted per kernel on the 4060; host seconds carried over; copies at the bus rate. This is the standard roofline with a latency term, and it matches what Chen 2015 found (bandwidth) and what Jia's latencies allow. It is the right structure.

**Where the 30% can hide a wrong verdict.**

1. **The held-out check never leaves the 4060.** It predicts a deck from other decks on the same card, where each kernel's binding term is unchanged. Measured here (script A3): on an A100, 37% of counted kernel time changes its binding term (FP64 to chain 20.8%, FP64 to memory 12.6%, memory to chain 3.4%). The efficiency fitted on one ceiling is applied to another. The 30% does not cover that.
2. **Chain latency is priced at 4 cycles per instruction.** That is Volta's single-precision figure; double is 8 and an L1 load 28. At 8 cycles, `tran_8192` falls to 2.2 to 3.2x and `tran_1024` to 0.30 to 0.56x.
3. **The L2 rate of every DC card is an estimate** (V100's measured 2,155 GB/s times a vendor ratio), and memory binds 51% of counted kernel time. At half the estimate, or at HBM rate, the three LU decks fall to 1.25 to 1.60, 1.33 to 2.18 and 1.86 to 3.32x.
4. **Host seconds are the laptop's.** The prediction is for an A100 attached to an i9-14900HX, which nobody rents. With host seconds at 1.5x, `logic_b4_10k` becomes 1.13 to 1.29x, `chain4k` 1.08 to 1.15x, `logic_p103_1k` 1.00 to 1.07x. The verdict needs the same machine's CPU wall.
5. Cross-block waits (panel after panel, column tickets) are outside the per-warp chain term; such kernels keep their measured time scaled by clock. Cycle counts per architecture are assumed equal.

**Verdicts inside the band (script A).** No deck is ambiguous between the model's own optimistic and conservative ends. Across the 30% band, 11 of 20 flip: every device-evaluation deck except `chain_p103_1k` and `pinv2000`, and two of the three LU decks.

| Brief's win-table statement | Inside the band | Verdict |
|---|---|---|
| Pre-layout single, H2: evaluation on the card 0.86 to 1.65x | 0.66 to 2.15x | undecided; "host" is the safe default, as written |
| Pre-layout sweeps, H2: transient lanes 3.1 to 4.1x at 8,192 | 2.4 to 5.3x | holds |
| Transient lanes at 1,024 points lose | 0.42 to 1.24x | holds |
| OP, AC, PSS, HB lanes lose | ceiling 0.27 to 0.49x | holds on any card |
| Post-layout single, H2: direct on the card 1.5 to 4.5x | 1.14 to 5.81x; one deck of three decided | **flips on two decks** |

## 3. GPU measurement plan (ten measurements)

Ordered by verdicts decided. Expected values are ESpice-model or argued.

| # | Measurement | Expected on an A100 | Decides |
|---|---|---|---|
| 1 | Microbenchmarks: DFMA, FFMA, HBM copy, L2-resident copy, both bus directions, empty launch with spin and blocking sync, driver start (`a100/ubench`, `espice calibrate`) | 9.7 and 19.5 TFLOP/s; HBM about 1.6 to 1.7 TB/s (Jia saw 83% of nominal on a V100); L2 4.5 TB/s (the estimate under test); 25 GB/s; 2 to 8 µs; 0.2 to 0.3 s | Every roofline term; the L2 estimate behind the LU row and the lane count |
| 2 | The 20 recorded decks under `--backend cuda` with the CUPTI trace (`tools/gpu_phases.py`) | The table in script A | Every ESpice-model cell of the win table |
| 3 | The same decks under `--backend cpu` on the rented host, lanes at 8 and at all cores | Unknown; this is the same-machine baseline | Whether each H2 cell survives its own host; server-CPU scaling for free |
| 4 | Batched refactor at W = 1, 4, 16, 64, 256 on `sram_bsim4_10k` and a 1k deck | 64 lanes cost 2.0 to 3.3 single calls on sram, 5.6 to 11 on logic; knee at 20 to 61 and 4 to 13 lanes | The free-lane field; B2, B6 (its kill line is 4x), ESpice G9, the ensemble cell |
| 5 | Shared-factor multi-right-hand-side solve at W = 1 to 256, with and without 16-column panels | At most 5.6e11 pairs/s, falling to 2.5e11 past L2; above 1e12 only with panels | B2 and B4 solve rates |
| 6 | ESpice's M0: growth test off against on; two-block hand-off through a done stamp; K barrier steps through shared and through global memory | Step 0.85 to 1.23 µs; barrier 30 to 100 cycles | The chain-step field; G2 go or no-go; ordering for depth (B7) |
| 7 | `arp_leval_bsim4va` at 1,024, 2,048, 4,096, 8,192 points | 0.8 to 1.6 ms at 8,192; up to 2.6 ms if latency is 8 cycles | Lane crossover on H2; the cycles-per-instruction constant |
| 8 | Device and host µs at 1, 64, 1,024, 16,384 instances, BSIM4 and PSP103 | Slowdown about 170x; break-even near 100 to 200 instances | The instance threshold on H2 |
| 9 | Native against emulated DGEMM, n = 1k to 16k; INT8 GEMM rate | Loses below about 4k on DC cards; at most about 3x on Hopper-class | B3; tensor-core fields |
| 10 | Two cards: `tran_8192` split by lane range, bytes compared with one card | Kernel time halves; wall 3.6 to 4.7 s becomes about 3.0 to 3.6 s (host 2.4 s stays) | Multi-card rule (ESpice #220's gate) |

**Renting.** Published price index (2026, opened): A100 80 GB from about $1.1/h (Thunder Compute) to $2.2/h (Runpod); H100 from about $1.7/h (Vast.ai marketplace) to $4.9/h (Lambda); H200 $4.5 to $5.4/h; B200 about $14/h as an AWS capacity block. Vast.ai and Runpod bill per second. Take an A100 80 GB first (it is the model's target), then an H100 for the second point; a two-card instance for measurement 10. Hardware counters (`ncu`, CUPTI) often need a privileged container or a plain VM, so check before paying (argued). **Time:** toolchain and first JIT about 1 h (ESpice saw 15 s to 1,001 s per large image); measurements 1 to 3 about 1 h; 4 to 8 about 1.5 h; 9 and 10 about 0.5 h. About 4 h on an A100 and 2 h on an H100: under $30 at these prices.

## 4. Platform breadth

### 4.1 Server CPUs (64 to 128 cores, AVX-512, NUMA)

- **Published.** CKTSO on a 16-core Xeon Gold 6130: factorization 1.27, 2.23, 3.5 and 4.86x at 2, 4, 8 and 16 threads; triangular solve 1.2, 1.63, 2.04 and 2.3x, limited by memory access; the elimination tree is tall and narrow. Basker: geometric mean 5.91x over KLU on 16 Sandy Bridge cores, 7.4x on 32 Xeon Phi cores, 5.2x on a 1,000-matrix Xyce sequence. Chen 2015: 16 NICSLU threads drew 92.75 GB/s on two E5-2690. EEspice (abstract): coloured parallel device evaluation reaches up to 45x on 64 cores when conflicts are few.
- **ESpice-measured.** 3.3x (BSIM4) and 1.8x (PSP103) at 8 threads. "Flat past 8" in the brief is not a measurement: `04-levers-cpu.md` C6 says the 8-lane cap is a constant and nothing past it was run. **Correct the brief.**
- **Does a server change a win-table cell?**
  - *Post-layout single run, incumbent:* no. Sparse LU saturates near 5 to 7x by 16 to 32 threads and the solve near 2.3x; the cell is LU-bound.
  - *Post-layout with B1:* B1 gains more than the incumbent. Its work is streaming (products, f32 mesh solves), which scales with memory channels (argued).
  - *Pre-layout sweeps, H1:* yes. The 4060's 1.54x at 8,192 points is against 8 P-cores; lanes are independent, so any host with four times those cores wins. On a server host the H1 cell is "CPU lanes" (argued).
  - *Pre-layout sweeps, H2:* probably. The A100's 3.1 to 4.1x is against 8 laptop P-cores. A 64-core AVX-512 host has roughly 9 to 11 times the laptop's nominal FP64 rate (unverified arithmetic from core counts and vector width). Until ESpice's one-thread-per-instance-and-lane kernel exists, CPU lanes tie or win there. Measurement 3 settles it.
  - *Ensembles (B4):* the win stands on every class; on a server H0 the lane count scales with cores.
- **Machine-file fields.** Sockets; cores per class; SMT; f64 SIMD width (4 or 8); FMA units per core; clock at full vector width; memory channels and measured stream bandwidth per socket; NUMA nodes; L2 and L3 bytes per core; an LU scaling row (refactor and solve gain at 1, 2, 4, 8, 16, 32 threads per F/n class); an evaluation scaling row per model at 1, 8, 16, 32, 64 threads.
- **Planner rules.** Threads per kernel come from the measured scaling row, never from the core count (LU threads stop at the row's knee). When lanes exist, give each lane one thread and fill the cores with lanes before threading inside a lane. Price streaming kernels at the smaller of flop rate and bandwidth share. Keep one factor's values on one NUMA node; place lane blocks per node. **Compare a card only with its own host's price.**

### 4.2 AMD GPUs through HIP

- **FP64 ratio.** Published (ROCm documentation): MI300X vector FP64 81.7 against FP32 163.4 TFLOPS, ratio 2; up to 304 compute units; 5.3 TB/s; a 4 MB L2 per chiplet. Its balance point is 7.7 flop/B, the most memory-bound card here. Published (Wikipedia): Radeon RX 7900 XTX, 7800 XT and 7600 at about 64:1. I recall other spec tables listing far higher Radeon FP64 rates; I could not open one (unverified). **AMD consumer FP64 is unknown until measured: low.**
- **Evidence that HIP-class cards do this work.** Published: Świrydowicz ran Ginkgo's sparse direct solver on an MI250X: factorization 3 to 4.8x and solves 1.9 to 3x over MA57, 20 to 40% faster than a V100. Ginkgo's batched solvers run on Frontier's MI250X.
- **What differs for the brief's rules.** (1) Wave width: Instinct executes 64 threads per wave where NVIDIA executes 32 (unverified, from memory; the ROCm page opened does not state it). ESpice's model divides threads by 32 and counts 64 flops per FP64 warp instruction; both constants become machine-file fields. A 64-thread block is one wave there, so divergent lanes idle more. (2) The L2 is 4 MB per chiplet against 40 to 50 MB: L2-resident working sets shrink tenfold, so lane counts fall to the HBM figure at once. (3) Bit equality of `g.math` and of every wide kernel against the width-1 oracle is proven on CUDA only; another compiler may contract or reorder. (4) Nothing has executed, so every HIP number is a prediction of a prediction.
- **Fields and rules.** `vendor`, `backend`, `wave_width`, `compute_units`, measured `fp64_ratio`, `l2_bytes_per_partition`, `hbm_rate`, and `oracle_passed` (kernel-image hash and date). **Rule: an answer-role kernel is never placed on a backend and card model whose bitwise oracle has not passed on that card.**

### 4.3 Several GPUs for ensembles

- **ESpice.** One LU across two cards is closed. A lane split across cards is landed with its gate pending (#220: bytes equal with and without `GOMPUTE_FAKE_DEVICES=2`).
- **Published.** PanguLU on 128 A100s is 2.53x geometric mean over SuperLU_DIST (ESpice read it): one factor across cards scales poorly. Ginkgo's batched solvers use 4 to 6 cards per node with independent batches. *Vendor claim* (Cadence): several cards are for decks that exceed one card's memory, and for very large designs.
- **Rule.** Split by contiguous lane range in proportion to each card's lane capacity; never split a factor. Replicate shared factors (B2's mesh, B4's nominal) on every card, once per topology. A card joins only if its share clears the single-card crossover. Kernel time scales with cards; host time does not, so the gain is capped by the host share: on `tran_8192` the model gives a second A100 about 1.2 to 1.3x on the wall, because 2.4 s of host work stays. One host thread per card.
- **Fields.** One row set per card (uuid, FP64, HBM, L2, memory, bus rate, NUMA node of its slot).

### 4.4 Apple and Intel GPUs: out

- Decisive and measured here: Gompute has no runtime for either (only CUDA and HIP).
- Apple: forum replies (not Apple staff) say neither Apple GPUs nor Metal support 64-bit floats; unverified officially, consistent with everything I know. The answer role is always f64, so only preconditioner or estimator-level kernels could run there.
- Intel: Intel's support article says its 11th-generation integrated and Arc discrete GPUs do not support double-precision shaders and that no support is planned. Intel's Max datacenter GPUs do run Ginkgo's batched solvers, but through SYCL, which Gompute lacks.
- No fields. The planner treats an unknown vendor as absent.

## 5. Candidates

None of these is a solver, and none beats the incumbent's arithmetic. They are planner and machine-file rules.

| | H1 Host ceiling gate | H2 Three-ceiling lane price | H3 Lane blocks across cards | H4 Backend oracle bit |
|---|---|---|---|---|
| Idea | Before any card price: `ceiling = cpu_price / host_part_of_gpu_path`. Below the margin, CPU, with no driver call | `W_free = t_step * min(pipe/4, l2/8 if W*bytes <= l2_bytes, else hbm/8) / (F/S_r)`; lanes past it cost linearly | Contiguous lane ranges per card; shared factors replicated; no factor split | Place answer-role kernels only where the width-1 bitwise oracle passed on that card model |
| Wins on | All classes: it removes losses | H2: prices B2, B6 and thick-circuit lanes | H1 and H2 ensembles and sweeps | HIP and any new card |
| Breaks | When host work is itself placement-dependent | While the L2 rate is unmeasured | Host share above about 50% | Never; it costs one calibration run |
| Class | exact | exact (placement) | exact | exact |
| ESpice verdict | Open, not closed: G1 stage 2 and #249 stage 4 ask for a `lanes` term | New. ESpice M4 states the L2 limit; the brief dropped it | #220 landed, gate pending; the two-card LU is closed and is not reopened | New |
| Needs | Host operations per lane and iteration as a feature | `l2_bytes`, `l2_rate`, `hbm_rate`, `chain_step_us` fields | Per-card rows | `oracle_passed` field |
| Prior art | Amdahl; ESpice Rule 1 | Roofline with cache residency | Ginkgo batched across cards | ESpice `ESPICE_GPU_LU_CHECK` |
| Kill experiment | Fails if it sends any deck of `placement.tsv` to the wrong side | Measurement 4: dead if the knee is at the pipe count | Measurement 10: dead if bytes differ or the gain is under 1.1x at 26% host share | None needed |
| Evidence | measured here: 9 of 20 decks decided, all correctly | argued | argued | argued |

H1's nine decks: the four host-bound lane families, plus `chain_p103_1k`, `chainb4_2000`, `pinv2000`, and the two logic 10k decks with the LU on the host (ceilings 1.07 to 1.25). All nine are CPU or tie on the 4060 by measurement.

## Experiments

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `h1_model_sensitivity.py` (output in `h1_output.txt`); reads ESpice's `gpu-phases.tsv` and `gpu_devices.json` as data | A: the model re-implemented, with the verdict of each deck across the 30% band. A2: perturbations. A3: binding-term changes. B: free lanes by pipe, L2 and HBM on four cards. C: the 120x roofline. D: one chain step from published latencies. E: flop per byte of a shared-factor solve. F: the admission bar. G: B6 and 64-lane batches re-priced | Reproduces the brief's five class ranges exactly. 11 of 20 decks flip inside the band; 37% of counted kernel time changes its binding term; 9 decks have a ceiling under 1.3. Free lanes on an A100: 55 / 263 by pipe, 13 / 61 by L2, 6 / 28 by HBM. B6: 0.8 to 12x where round 2 had 7 to 57x. Chain step 0.63 to 1.13 µs from published cycles | 0.04 s |

Nothing in the ESpice tree was executed; `gpu_extrapolate.py` was read, not run.

## Sources

**Opened this session**

- NVIDIA Developer Forums, kernel-launch latency thread. https://forums.developer.nvidia.com/t/any-way-to-measure-the-latency-of-a-kernel-launch/221413
- Jia, Maggioni, Staiger, Scarpazza, "Dissecting the NVIDIA Volta GPU Architecture via Microbenchmarking", arXiv:1804.06826 (PDF).
- Chen, Ren, Wang, Yang, IEEE TPDS 2015 (PDF). https://nics.ee.tsinghua.edu.cn/people/chenxm/papers/tpds15.pdf
- Świrydowicz et al., arXiv:2306.14337 (abstract and PDF).
- Chen, "CKTSO", arXiv:2411.14082 (abstract and PDF).
- Booth, Rajamanickam, Thornquist, "Basker", arXiv:1601.05725 (PDF).
- Bao, Chitnis, "EEspice", arXiv:2604.03079 (abstract).
- Gulati, Croix, Khatri, Shastry, "Fast Circuit Simulation on Graphics Processing Units", 2009 (PDF). https://people.engr.tamu.edu/sunilkhatri/projects-web/papers/kanu-cktsim.pdf
- Ginkgo SC25 poster. https://icl.utk.edu/files/print//ginkgo-sc25.pdf
- "Performance Portable Batched Sparse Linear Solvers", OSTI 1962268 (abstract).
- Peng, Tan, "GLU3.0", arXiv:1908.00204 (abstract only; no CPU or per-level figures there).
- Ozaki, Uchino, Imamura, "Ozaki Scheme II", arXiv:2504.08009 (abstract).
- NVIDIA blog on floating-point emulation in cuBLAS. https://developer.nvidia.com/blog/unlocking-tensor-core-performance-with-floating-point-emulation-in-cublas/
- NVIDIA H200 and A100 product pages. https://www.nvidia.com/en-us/data-center/h200/ , https://www.nvidia.com/en-us/data-center/a100/
- G. Lockwood, B200 notes. https://glennklockwood.com/garden/processors/b200
- AMD ROCm documentation, MI300 microarchitecture. https://rocm.docs.amd.com/en/latest/reference/gpu-arch/mi300.html
- Wikipedia, "GeForce RTX 40 series" and "Radeon RX 7000 series" (specification tables).
- Cadence blog, Spectre GPU integration (*vendor claim*). https://community.cadence.com/cadence_blogs_8/b/cic/posts/spectre-tech-tips-gpu-integration-in-analog-circuit-simulation
- Synopsys blog, PrimeSim SPICE on GPU (*vendor claim*). https://www.synopsys.com/blogs/chip-design/accelerating-accuracy-primesim-spice-gpu.html
- GPU cloud pricing index, 2026. https://hackceleration.com/labs/pricing-index/gpu-cloud-pricing
- Intel support article 000089817. https://www.intel.com/content/www/us/en/support/articles/000089817/graphics.html
- Apple Developer Forums thread 709663 (user replies only).

**Seen but not read**

- CKTSO-GPU repository (three attempts; the fetch service's limit on that site, not a refusal by it). ESpice's page read it.
- TechPowerUp GPU pages for the RTX 4060 Mobile and RX 7900 XTX (robots-disallowed).
- Search hits not opened: Tom's Hardware on Arc FP64, AMD's MI300X data sheets, AnandTech on B200, Vast.ai's price guide, the Ginkgo and Kokkos batched papers in full.

**Not verified**

- Server CPU figures (channels, vector units, clocks): arithmetic from memory.
- AMD wave widths; MI250X FP64 rate; any Radeon FP64 rate other than Wikipedia's table.
- A100 40 GB at 1,555 GB/s and the H100 page (round 2 opened the latter; I did not).
- Native DGEMM at 0.62 TFLOPS on an RTX 4090 (round 2's reading).
- The 13x against 23x discrepancy for RTX PRO 6000 Blackwell.
- Every L2 bandwidth except the V100's.
