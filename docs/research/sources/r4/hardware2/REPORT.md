# Round 4, lane `hardware2`: server CPUs, the low-confidence GPU claims, and GPU study without a card

No GPU ran in this lane. Labels: **measured here** (this 2-core Xeon, or NVIDIA's `ptxas` and my PTX interpreter on this machine), **published** (opened this session), **ESpice-measured**, **ESpice-model**, **argued**, **unverified**. The `gpu` lane has Modal access; `FOR_GPU.md` hands it kernels, cubins, oracle vectors and expectations (measurements G1 to G7). I called Modal's read-only `environment_info` once before the lead's note and ran nothing there.

## 0. Bottom line

1. **A card is not needed to count.** NVIDIA's assembler is on PyPI. With it and a 190-line PTX interpreter I have machine-instruction counts, FP64-pipe slots, bytes and a dependency schedule per element for five kernels, and bit-exact reference outputs. Three facts came out that no earlier round had:
   - `ptxas` leaves `mul.rn.f64` + `add.rn.f64` as DMUL + DADD; the same pair without `.rn` becomes one DFMA. The toolchain lane's open item is settled at the assembler level.
   - An f64 divide is 22 to 23 machine instructions with **8 on the FP64 pipe**; `sqrt` 26 to 30 with 8; `rcp` 16 to 17 with 5. On an FP64-poor card a divide costs eight multiplies.
   - Taking the lane index by integer division costs more than the arithmetic: the batched-refactor kernel is 151 instructions for 2 FP64 operations.
2. **"How many lanes" has two answers, and the solve's is large.** A batched refactor through an index stream moves 32 to 44 bytes per pair and lane (counted from PTX), so round 3's own-factor counts (4 to 13 and 20 to 61) hold only for ESpice's column form at 8 bytes. A multi-right-hand-side solve on a shared factor is never arithmetic-bound, but it is latency-bound first: about 40 to 140 lanes are free on an A100 when a level holds about 5,000 entries. Two published batch curves have this shape.
3. **The 120x figure survives** an independent count: 0.9 to 1.5 µs for one thread of a toy MOSFET body on an A100 against 33 ns scalar here.
4. **A server changes two cells and unsettles one.** A two-socket 2026 server lists 0.9 to 3.2 TB/s of memory bandwidth in theory, the order of an A100's HBM. Against a 64-core host, H1 sweep lanes lose; H2 sweep lanes are undecided (0.5 to 2.2x).
5. **Width 8 is not a default.** Measured here: 1.23 to 1.26x over width 4 on pure arithmetic, 1.05x on the `exp` body, 0.91 to 0.94x on the body with scalar `log1p`.

## 1. The low-confidence claims

### 1.1 Lanes a batched sparse factorisation carries

**Published.**
- SABLE (arXiv:2606.07099): batched power flow on an RTX 4090, cuDSS, block-diagonal stacking, FP64 Jacobians and FP32 solves. 1,354 buses: 5.4 ms at batch 4, 22.3 ms at 256, so 64x the lanes for 4.1x the time. 25,000 buses: 253.7 ms at 128 and 493.9 ms at 256, linear; the page summary derives about 3.7 ms per scenario at batch 4 against 1.9 to 2.0 at 128 and 256 (derived, not a table value).
- Wang et al. (arXiv:2101.02270): own batched FP64 LU refactorisation with level scheduling, two GTX 1080. Time per power flow is flat after about 2,000 systems; a batch of 512 leaves under one active warp per SM; the 9,241-bus case stops at 2,048 lanes for 8 GB. Against six cores with threads and AVX2 lanes: 1.7x (300 buses), 3.7x (2,869), 3.6 to 4x (9,241). The authors put the limit in the serial levels, where few columns can be factorised at once.
- arXiv:2610.27930: a cuDSS batched solver on an RTX PRO 6000 Blackwell "matches the CPU's throughput on the largest grids" against two EPYC 9135 (32 cores), whose throughput reaches about 16x one core. Batches 1 to 16,384, grids to 70,000 buses.
- NVIDIA forum (cuDSS 0.8.0 uniform batch): batch 15 took 5.2 s of solver time for 32,768 systems and batch 16 took 200 s; NVIDIA staff call it a known dispatch issue fixed in the next release. A second thread reports NaN results above about 160. The library is not yet a reference.
- Survey arXiv:2602.14289: SuperLU_DIST's batched interface is "an order of magnitude faster" than MAGMA's batched banded and dense solvers; no batch-size curve.

**Roofline, measured here from PTX.** `raw_refactor_pairs` (index-stream replay, one thread per pair and lane) loads 36 bytes and stores 8 per pair-lane; 12 of the 36 are indices shared by all lanes. That is 2 FP64 instructions per 32 to 44 bytes against an A100 balance of 3 instructions per byte: memory-bound by 48 to 67x. ESpice's M4 design (a block walks one column for W lanes, values at `slot * W + lane`, index loads once per warp) is 8 bytes per pair-lane, memory-bound by 12x.

| Form | Bytes per pair-lane | Free lanes, logic deck | Free lanes, sram deck |
|---|---|---|---|
| FP64 pipe only (brief, withdrawn in round 3) | - | 55 | 263 |
| ESpice column form, L2 estimate (r3) | 8 | 9 to 13 | 43 to 61 |
| ESpice column form, HBM (r3) | 8 | 4 to 6 | 20 to 28 |
| Index-stream replay, HBM (this lane) | 32 | 1 to 1.5 | 5 to 7 |

**Revised.** "Free own-factor lanes on an A100 are single digits to a few tens for 10k-class thick decks": **medium** (was low). The shape is now in two independent published curves (small systems carry tens to thousands of lanes because one system is latency-bound; a 25,000-bus system is linear by 128). The knee itself stays **low** until G2 runs. What stays low however much is read: the L2 rate.

### 1.2 Shared factor with many right-hand sides

- **Published.** Liu et al., SC23 (SuperLU_DIST 3D solve; A100 against a 64-core EPYC 7763): 4.6 to 6.5x at one right-hand side and 3.7 to 5.2x at 50. On MI250X: 1.6 to 1.8x and 2.2 to 2.9x. No circuit matrix. The survey states the solve's arithmetic intensity is O(1), like a sparse product.
- **Measured here from PTX.** Per factor entry: 8.25 instructions, 2 on the FP64 pipe, 20 bytes loaded (8 if the factor is cached and only `x` is per lane). In an in-order pipeline with published Volta latencies an entry costs 76 cycles (two dependent loads, a multiply, a subtract). A row of 16 entries is 1.0 µs on an A100 and a row of 64 is 3.6 µs; on an H100 0.72 and 2.6 µs.
- **Revised.** It never becomes arithmetic-bound: **medium-high** (was low). The useful statement is different: a level costs its latency floor (the row chain or a launch, 1 to 5 µs) until `W * 8 B * entries_per_level` reaches that floor at the memory rate. `W_free = t_level * rate / (8 * entries_per_level)`: 40 to 140 on an A100 at 5,000 entries per level, under 10 at 100,000. **Low** for the magnitude. The SC23 result (no gain from 1 to 50 right-hand sides on an A100) is the fat-level end of this formula. Settles it: G3.

### 1.3 Solve depth with inverted blocks or partitioned inverses

- **Published.** Yamazaki, Rajamanickam, Ellingwood (Kokkos Kernels; slides, OSTI 1813285): supernodal level-set solve up to 8.3x over cuSPARSE on a V100; "up to 17.5x using the partitioned inverse"; "up to 8.7x" with inversion on a 27k structural matrix. Matrices are structural, thermal and one power grid (`ACTIVSg70K`). **No circuit matrix.** Inversion adds set-up time (one table shows about 7.3 against 0.6; columns garbled). The 12.4x that round 3 cites does not appear in the slides; it may be in the paper (unverified).
- ShyLU-node (arXiv:2506.05793): the solve "is often limited by either latency or bandwidth"; one variant exists to cut kernel launches.
- **Revised.** 2 to 17x over a level-set cuSPARSE baseline on finite-element factors: **medium-high**. On circuit factors: **low**, and it stays low by reading, because nothing published measures one and cuSPARSE is a weak baseline. Settles it: G6 plus an inverse-product kernel on a real sky130 factor.

### 1.4 Evaluation plus LU on an A100 at 1.5 to 4.5x

- **Published, new this round.** Power flow end to end, one GTX 1080 against 6 cores with AVX2: 1.7 to 4x. Tacho numeric factorisation, one A100 against a 64-core EPYC 7763 on a 2.2M-unknown finite-element problem: 4.3x at 64 ranks (21x against 4 ranks). EEspice (64-core Threadripper, BSIM4, KLU) has no GPU result and names cuDSS as future work. A workstation Blackwell card equals 32 server cores on batched grids (above).
- No open end-to-end GPU SPICE measurement against a multi-core baseline newer than Chen 2015 turned up in this session's searches.
- **Revised.** "Low single digits against 6 to 16 cores, parity against 32 to 64": **medium** (three more sources). The figure 1.5 to 4.5: **low to medium**, unchanged. It stays low by reading: every source is another workload. Settles it: r3's measurements 2 and 3.

### 1.5 "About 120x slower per GPU thread"

- **Measured here.** Toy MOSFET body (8 inputs, 12 outputs, `exp`, `log1p`, `sqrt`, 7.7 divisions executed): 233 PTX instructions executed of 304; 418 to 595 machine instructions estimated of 760 static; 175 FP64-pipe slots. In-order schedule 1,293 cycles; 1,672 to 2,380 at 4 cycles per instruction; 2,169 if every instruction waits for the last. One thread: 0.92 to 1.54 µs on an A100 (1.41 GHz), 0.63 to 1.06 µs on a 4060 (2.04 GHz).
- The same body here: 33 ns scalar, 14 ns per element at width 4. Ratios on a 4060: 19 to 32x scalar to scalar, 45 to 76x against this Xeon's four lanes; against a 5 GHz laptop core at roughly twice this Xeon (unverified) 40 to 75x and 100 to 175x. On an A100, 28 to 47x scalar against this Xeon.
- **Revised.** 50 to 200x against a SIMD laptop core: **medium-high**, now from a second, independent count. "120": **medium**. I ran no separate literature search for single-thread GPU latency. Settles it: G4.

### 1.6 Revised table

| Claim | Was | Now | What settles it | With `gpu` lane |
|---|---|---|---|---|
| Explicitly rounded mul and add stay unfused on the card | unverified | **high** at the assembler (measured here) | bitwise oracle on the card | G5 |
| f64 divide and sqrt cost 8 FP64-pipe slots | not stated | **high** (measured here, three architectures) | nothing | - |
| Own-factor free lanes: single digits to tens | low | **medium** for shape, **low** for the knee | batched refactor at 1 to 256 lanes | G2 |
| Shared factor becomes FP64-bound | low | refuted, **medium-high**; latency-bound first | multi-RHS solve at 1 to 256 lanes | G3 |
| Free lanes of a shared-factor solve: 40 to 140 at 5,000 entries per level | new | **low** | the same | G3 |
| Inverted blocks or partitioned inverse: 2 to 17x over level-set cuSPARSE | medium (one figure) | **medium-high** on FE factors, **low** on circuit factors | inverse products against level schedule on a circuit factor | G6 |
| Chain step about 0.85 µs | medium | **medium**; PTX schedule gives 1.0 µs for a 16-entry row | ESpice's M0 triple | G6, r3-6 |
| Evaluation plus LU 1.5 to 4.5x on an A100 | low to medium | **low to medium** | three 10k decks on the card and its host | r3-2, r3-3 |
| GPU thread 50 to 200x slower | medium to high | **medium-high** | ns at 1 to 1e7 instances | G4 |
| Toy evaluation is byte-bound on H2, pipe-bound on H1 | new | **medium** (roofline from counted bytes) | the same | G4 |
| L2 rate of any datacenter card | unknown | **unknown** | L2-resident copy | G1 |

## 2. Studying GPU behaviour without a card

| Tool | Result |
|---|---|
| `ptxas` 12.9 from the PyPI wheel `nvidia-cuda-nvcc-cu12` (95 MB, installed in 2 s) | **Works, used.** Assembles the spike's PTX for sm_80, sm_89, sm_90 (sm_100 needs a newer PTX version than 7.8). Gives machine code size, registers per thread, and the lowering of every operation. No disassembler is on PyPI, so opcodes were identified by differential assembly: a kernel with N copies of one operation, assembled for two N |
| PTX interpreter (`ptx_interp.py`, mine) | **Works, used.** Executes the emitted PTX in IEEE doubles, one thread at a time. Checks: bit-equal to NumPy loops for assembly, both triangular solves and the batched refactor; `exp` body within 2.8e-16 of libm and bit-equal on 98.4% of 1,024 points; MOS body within 6e-16. Gives executed counts, bytes per buffer, the in-order schedule and `oracle_*.npz` |
| Accel-Sim 2.0 / GPGPU-Sim 4 (README opened) | **Not tried.** Trace-driven mode needs SASS traces taken with NVBit on a real GPU; A100, H100 and H200 configurations are trace-only. PTX execution-driven mode needs no GPU but lists only a QV100 (V100-class) configuration. It builds against CUDA 12.8 on Ubuntu 24.04 and wants a runtime-API host program; the spike launches raw PTX through the driver API. Claimed accuracy on H100 traces: 99% correlation, 13.4% mean absolute cycle error. Needs: the CUDA toolkit, a CUDA C port of the kernels, a source build; about a day, and V100 only |
| MGPUSim, gem5 GPU models, PPT-GPU, the Hong-Kim analytical model | Not opened (unverified). From memory they model older AMD architectures or need traces from a card |

**Can any give a trustworthy estimate?** Counts: yes, high. Chain latency: medium; the latencies are Volta's, applied to Ampere and Hopper. Memory: only the HBM ceiling; nothing reproduces the L2.

**Counts per element** (measured here; machine instructions are for sm_80, executed values are estimates between the PTX count with measured lowering and that count scaled to the assembler's static size):

| Kernel | PTX executed / static | Machine instr. executed / static | FP64-pipe slots | Bytes loaded / stored | Schedule, cycles |
|---|---|---|---|---|---|
| `raw_diode` | 71 / 118 | 93 to 164 / 245 | 34 | 16 (+16 table) / 8 | 367 |
| `raw_mos` | 233 / 304 | 418 to 595 / 760 | 175 | 64 (+16 table) / 96 | 1,293 |
| `raw_assemble` (4.5 contributions) | 78 | 71 / 90 | 4.5 | 62 / 8 | 438 |
| `raw_sptrsv_level`, per factor entry | 8.25 | 8.25 | 2 | 20 / - | 76 |
| `raw_refactor_pairs`, per pair-lane | 52 | 70 to 109 / 151 | 2 | 36 / 8 | 287 |

**Roofline, ns per element** (pipe from datasheet FP64 rates, 4060 from ESpice's measured 207 GFLOP/s; memory at 83% of nominal HBM; issue at 4 warp instructions per SM per cycle, argued; SM counts and clocks not opened this session):

| Kernel | RTX 4060 laptop | A100 80 GB | H100 SXM |
|---|---|---|---|
| `raw_diode` | 0.33, pipe | 0.015, memory | 0.0086, memory |
| `raw_mos` | 1.69, pipe (memory 0.71) | 0.100, memory (pipe 0.036) | 0.058, memory (pipe 0.010) |
| `raw_assemble` | 0.31, memory | 0.044, memory | 0.025, memory |
| `raw_refactor_pairs` | 0.19, memory | 0.027, memory | 0.016, memory |

This Xeon runs the toy MOS body at 14 ns per element on one thread. A real BSIM4 evaluation is about 2,630 cycles on ESpice's laptop, roughly 30 toy bodies; at 30x the pipe slots an A100 would be pipe-bound near 1.1 ns per instance, against ESpice's modelled 5.6 ns (argued).

## 3. Server CPUs

### 3.1 Published scaling

| Source | Machine | Result |
|---|---|---|
| ShyLU-node, Basker on Xyce matrices | Xeon Platinum, 1 to 16 threads | Factor plus solve 7.9x, 7.7x, 6.7x, 2x and 1.0x on five matrices; Pardiso 6.4x and 2.3x on two of them. Nothing past 16 |
| CKTSO (r3) | 16-core Xeon Gold | Refactor 4.86x, solve 2.3x at 16 |
| EEspice | Threadripper PRO 5995WX, 64 cores, BSIM4.8.2 | Device evaluation up to 45x at 64 threads with one colour; 4.4x with 26 colours at 1,000 devices; under 1x at 334 colours. The KLU solve then dominates: 29.6 s of 47.2 s on the largest circuit |
| Wang et al. | i7-8700, 6 cores | About 6x from threads; SIMD across the batch 2 to 3x on small grids, 1.15x at 2,869 buses, where last-level cache misses rose from 0.1% to 5 to 25% |
| arXiv:2610.27930 | 2x EPYC 9135, 32 cores | Batched solves reach about 16x one core |

Commercial core-scaling claims were not opened this round.

### 3.2 Memory bandwidth

Published (AMD white paper, theoretical peaks per socket, not measurements): EPYC 9004, 12 channels of DDR5-4800, about 460 GB/s, 4.8 GB/s per core at 96 cores; EPYC 9005, DDR5-6400, about 614 GB/s, 3.2 per core at 192; EPYC 9006, 16 channels of DDR5-8000, about 1.0 TB/s, or 1.6 TB/s with MRDIMM-12800; Xeon 6, 12 channels of MRDIMM-8800, up to 845 GB/s as AMD states it. Eight channels of DDR5-4800 are 307 GB/s by the same per-channel figure (arithmetic).

Demand, measured here: the toy MOS body moves 256 bytes per element with write-allocate in 14 ns, 18 GB/s per core. Cheap bodies (diode, level-1 MOS, assembly, residual passes) therefore reach the ceiling at about 17 cores per socket on 8 channels and 34 on 12 channels of DDR5-6400 (argued). A BSIM4-class body at about 0.8 µs per evaluation and 1 to 2 KB per instance (unverified) needs 1.3 to 2.5 GB/s per core and is compute-bound at 64 cores.

### 3.3 Measured here

Xeon guest, 2 cores, 2.3 GHz nominal, AVX-512 (model id 167 under KVM; AMX and AVX512-FP16 flags, 504 MiB L3 reported). Six other agents share it. Run 1 was at load 0.9 and is the only clean run; runs 2 to 4 were at load 3 to 5 and are used only for ratios of short timings.

| Body, ns per element, one thread | W=1 | W=4 | W=8 | W8 over W4 |
|---|---|---|---|---|
| `poly` (16 Horner steps), L1 | 4.75 | 1.29 | 1.04 | 1.23x |
| `diode` (`exp`), L1 | 4.44 | 1.71 | 1.63 | 1.05x |
| `mos`, L1 | 33.4 | 14.0 | 15.4 | 0.91x |
| `axpb`, L1 | 0.27 | 0.16 | 0.13 | 1.23x |
| `pairs` (8 lanes per nonzero), L1 | 1.61 | 1.63 | 1.75 | 0.93x |
| `mos`, beyond L2 | 34.2 | 18.1 | 20.6 | 0.88x |
| `diode`, beyond L2 | 4.95 | 2.45 | 2.63 | 0.93x |
| `poly`, beyond L2 | 5.30 | 2.27 | 2.15 | 1.06x |
| `axpb`, beyond L2 | 1.64 | 1.73 | 1.62 | 1.07x |

- **Threads, 1 to 2 (run 1).** L1: `poly` 1.64 to 1.96x, `diode` 1.57 to 1.99x, `mos` 1.72 to 1.87x. Beyond L2: 1.07 to 1.31x on every body. One thread streams about 20 GB/s and two about 24 GB/s: this guest's slice, not a server figure.
- **Memory against compute.** Leaving L1 costs `axpb` 10x, `poly` 1.8x, `diode` 1.4x, `mos` 1.3x at width 4. The vector gain of `poly` falls from 3.7x to 2.3x.
- **Lanes per cache line (loaded runs, ratios only).** A refactor pair on eight adjacent lanes costs 1.2 to 2.4x the same pair on one lane (L1 1.7 to 2.4, L2 1.2 to 1.4, beyond L2 0.9 to 1.4), so 3 to 7x less per lane. SIMD width changes it by under 10%: the loop is bound by a load-store dependency.
- **Shared factor, eight right-hand sides side by side (loaded run).** 0.7 to 1.3 ns per factor entry for all eight in cache, 2.5 to 3.7 beyond L2.

### 3.4 Which cells change on a 64-core host

Lane throughput against the 8-P-core laptop: 64 cores at 0.55 to 0.75 of a laptop core (unverified) and a published parallel efficiency of 0.5 to 0.7 at 32 to 64 cores give **2.4 to 4.7x** (argued).

| Cell | Brief | On a 64-core host | Confidence |
|---|---|---|---|
| Pre-layout sweeps, H1 | Transient lanes past 2.7k to 4.8k points | CPU lanes at every measured length: 1.54x becomes 0.33 to 0.64x | **medium** |
| Pre-layout sweeps, H2 | 3.1 to 4.1x at 8,192 points | 0.66 to 1.7x; 0.5 to 2.2x inside the model band: undecided | **low** |
| Post-layout single, H2 | 1.5 to 4.5x | Evaluation scales with cores, LU by 1 to 1.6x past 8 threads: 0.6 to 2.5x, undecided | **low** |
| Post-layout corners, H2 (B2) | candidate, 2.0 to 2.7x less work | The same saving applies on the server: eight lanes share a line. The card's edge is HBM over DDR, 1.6 to 3x for an A100 against a two-socket host (theoretical rates) | **low** |
| Pre-layout single, any | Incumbent on host | Unchanged; cheap-model evaluation stops scaling at 17 to 34 cores per socket | **medium** |
| Post-layout single, H0 | Nested-dissection direct | Unchanged: LU-bound, published scaling ends at 16 threads | **medium** |
| Host-bound lanes (OP, AC, PSS, HB) | lose on any card | Unchanged, and more so | **high** |

### 3.5 Machine-file rows for a server (added to round 3's list)

Sockets; NUMA nodes and cores per node; SMT; memory channels populated and DIMM speed per socket; stream bandwidth measured at 1, half and all cores of one node and of all nodes; L2 bytes per core; L3 bytes per node; clock at full width for 256-bit and 512-bit code; **lane width per kernel** (4 or 8, by measurement); per model, ns per instance in L2 and bytes per instance; LU refactor and solve gain at 1 to 64 threads per F/n class; first-touch policy.

## 4. Measurement plan, updated

**GPU.** `FOR_GPU.md` G1 to G7 replace round 3's measurements 1, 4, 5 and 8 with launchable kernels, add the bitwise oracle (G5) and the per-level latency (G6), and keep round 3's 2, 3, 6, 7, 9, 10 as G8 to G12. Changes of substance: G2 sweeps pairs per launch as well as lanes, because the free-lane count is a function of both; G3 reports the knee, not whether it is FP64-bound; G2 tests one sharp prediction (lanes 1 to 4 cost the same on random indices if a 32-byte sector is the unit; unverified).

**CPU server (three).**

| # | Measurement | Command or asset | Expected | Decides |
|---|---|---|---|---|
| S1 | Width, threads to 64, three cache regimes, first touch off and on | `bin_x86_64_v3/bin/spike 4194304 5 64 0 100`, then `... 64 1 100` (`bin_x86_64_v4` for AVX-512; glibc 2.28 or newer) | Compute bodies at 0.8x cores or better in L1 and L2; `axpb` flat past 8 to 16 threads; first touch worth up to 2x in the memory regime on two sockets (argued) | The bandwidth ceiling, lane width per kernel, the NUMA rule |
| S2 | ESpice `--backend cpu` lanes at 8, 16, 32, 64 on `tran_8192` and the three 10k LU decks (round 3's measurement 3) | ESpice | Unknown | Both sweep cells; "flat past 8" |
| S3 | Threaded refactor and solve at 1 to 64 threads on the three sky130 matrices under nested dissection | `r3/netlists` matrices; any threaded LU | 5 to 8x by 16 threads; unknown beyond | The post-layout single-run cell on a server |

## 5. Candidates

| | K1 Two-count lane price | K2 Bandwidth-capped evaluation | K3 Factor replica per NUMA node | K4 Static card census |
|---|---|---|---|---|
| Idea | Own-factor lanes: `W = t_step * rate / (B * pairs_per_step)` with B counted from the kernel (8 for the column form, 32 to 44 for an index stream). Shared-factor solve: `W = t_level * rate / (8 * entries_per_level)` | Threads for a streaming kernel = min(cores, stream bandwidth / bytes per ns of that kernel); chunk instances so one chunk's columns fit L2 | A read-only shared factor is copied once per node; lane blocks are first touched by their thread | At build time run `ptxas` and the PTX interpreter on every kernel; store instructions, FP64 slots (divide and sqrt as 8), bytes and registers per element in the kernel registry; fail the build on a regression |
| Wins on | H2: prices B2, B4, ensembles | H0 server | H0 server, two sockets | H1 and H2: price inputs without a card; H1: divide pricing |
| Why | bytes and depth | bytes | bytes | counts |
| Breaks | L2 rate unmeasured; per-level latency assumed | Where the model's bytes per instance are unknown | One socket; factors that change every step | Loops with data-dependent trip counts need a fixture |
| Class | exact (placement) | exact | exact | exact (tooling) |
| ESpice verdict | Refines M4, which has the interleaved layout and the L2 limit; not closed | C6 caps lanes at 8 by a constant; open | None found | ESpice has a host census build; the GPU check took 41 min of `ptxas`. Reopen: none needed |
| Needs | `pairs_per_step`, `entries_per_level`, bytes per pair from the registry | Stream bandwidth row; bytes per instance from the device contract | NUMA rows | The PyPI wheel in the build environment |
| Prior art | Roofline with cache residency; round 3's H2 rule | Roofline | First-touch placement | GPGPU-Sim's PTX mode |
| Kill experiment | G2 or G3 knee more than 3x from the formula | S1: memory-regime bodies scale linearly to all cores | S1: first touch changes the memory regime by under 10% on two sockets | G4: measured ns per element more than 2x from the binding term on both cards |
| Evidence | argued, from measured-here counts | measured here (2 threads) and argued | argued | measured here (counts); prediction argued |

Killed here: width 8 as a default (measured); Accel-Sim as a route to A100 or H100 numbers without a card (README); "line-packed lanes" as a new idea (it is ESpice's M4 layout; I only measured its CPU effect).

## Experiments

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `ptx_static.py` | Opcode histogram and static dependency depth of round 3's PTX | `raw_mos` 304 instructions, 133 f64 operations, 35 branches | 0.1 s |
| `sass_static.py` | `ptxas` lowering per PTX operation by differential assembly; machine code size of round 3's kernels for sm_80, sm_89, sm_90 | divide 22 to 23 instructions with 7 DFMA and 1 DMUL; `.rn` pairs unfused; `raw_mos` 760 instructions | 2 s |
| `mk_cubins.py` | The same for this lane's kernels; writes `spike2_sm_*.cubin`, `sass_counts_spike2.*` | `raw_refactor_pairs` 151; `raw_sptrsv_level` 306 | 2 s |
| `ptx_interp.py` (output in `ptx_interp_output.txt`, `ptx_dynamic.json`) | Executed counts, bytes, schedule, oracles, roofline | tables in section 2 | 2.4 s |
| `spike2/` (Zig 0.17.1; `zig build -Doptimize=ReleaseFast`), logs `cpu_bench_run1.log` (clean), `cpu_bench_v2_run1.log`, `cpu_bench_v2_run3.log` (loaded) | Width 1, 4, 8; threads 1 and 2; three cache regimes; lanes per line; shared-factor solve | tables in 3.3 | build 27 to 80 s; run 9 to 45 s |

Round 3's spike and Gompute were copied into this workspace before building; nothing ran inside another tree.

## Sources

**Opened this session**
- Wang et al., "Fast Parallel Newton-Raphson Power Flow Solver for Large Number of System Calculations with CPU and GPU", arXiv:2101.02270 (ar5iv, both halves; figures not readable).
- Park, Song, Kim, "SABLE", arXiv:2606.07099.
- "Benchmarking CPU, GPU, and ML Power-Flow Solvers from 14 to 70,000 Buses", arXiv:2610.27930.
- NVIDIA Developer Forums, "Surprising behaviour for cudss, uniform batch mode", thread 382920.
- Liu et al., SC23 3D sparse triangular solve, https://crd.lbl.gov/assets/Uploads/SC23_3DSpTRSV_final.pdf
- Yamazaki, Rajamanickam, Ellingwood, supernode-based triangular solver (slides), https://www.osti.gov/servlets/purl/1813285
- "ShyLU node", arXiv:2506.05793.
- Bao, Chitnis, "EEspice", arXiv:2604.03079 (full text; its Figure 6 values not readable).
- "Parallel Sparse and Data-Sparse Factorization-based Linear Solvers", arXiv:2602.14289 (first 100,000 characters).
- Accel-Sim framework README, https://github.com/accel-sim/accel-sim-framework
- AMD, "Scaling memory bandwidth on AMD EPYC 9006 server CPUs" (white paper; theoretical figures only).
- NVIDIA PTX ISA page (opened; truncated before the floating-point sections, so not used as evidence).

**Seen but not read**
- Dell InfoHub STREAM page (redirected); openbenchmarking.org Turin and Xeon 6980P results; CUDSS.jl uniform-batch documentation; NVIDIA's cuDSS blog; Ding et al. multi-GPU triangular solve; Basker at OSTI 1332050 and 1499033; a Semiconductor Engineering piece on GPU circuit simulation; IEEE TC 10.1109/TC.2020.3032343.

**Not verified**
- SM counts and clocks (A100 108 and 1.41 GHz, H100 132 and about 1.98 GHz, 4060 24 and 2.04 GHz); four issue slots per SM per cycle; a 32-byte sector as the unit of GPU memory traffic.
- Volta latencies applied to Ampere and Hopper; my cycle figures for divide, sqrt and integer division.
- Server core speed against a laptop P-core; measured STREAM as a fraction of the theoretical peak; AVX-512 behaviour on AMD cores.
- Bytes per BSIM4 instance; the 12.4x partitioned-inverse figure; that the card's software divide is correctly rounded.
- MGPUSim, gem5 GPU models, PPT-GPU, the Hong-Kim model; commercial thread-scaling claims.
