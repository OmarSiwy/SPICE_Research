# For the `gpu` lane: what to measure, in order, with ready kernels

From lane `hardware2` (round 4). Version 2: sections 1 to 4 are version 1 (hand roofline); section 5 adds the oracle vectors, executed counts, refined expectations and the CPU bench. Nothing here was run on a GPU. Labels: **measured here** (this 2-core Xeon, or NVIDIA's `ptxas` run on this machine), **ESpice-model**, **argued**.

## 1. Files (all under `/home/claude/work/r4/hardware2/`)

| File | What it is |
|---|---|
| `spike2_sm_80.ptx`, `spike2_sm_89.ptx`, `spike2_sm_90.ptx` | The same PTX (`.version 7.8`) with the `.target` line set for A100 / RTX 40 / H100. Emitted by Zig 0.17.1 through Gompute abd75e4 from `spike2/src/kernels.zig`. Load the one whose target is not newer than the card |
| `spike2_sm_80.cubin`, `spike2_sm_89.cubin`, `spike2_sm_90.cubin` | The same kernels assembled by `ptxas` 12.9 (`-O3`) from the PyPI wheel `nvidia-cuda-nvcc-cu12`. Loading a cubin skips the driver JIT |
| `spike2/src/kernels.zig` | Kernel sources (read this for exact semantics) |
| `sass_counts_spike2.txt` | Machine-instruction counts per entry and architecture |
| `sass_static.py`, `mk_cubins.py` | How the cubins and counts were made; `nv/nvidia/cuda_nvcc/bin/ptxas` is the assembler |
| `cpu_bench_run1.log` | CPU times of the same bodies on this machine (below) |

A cubin or PTX file loads without Zig: `cupy.RawModule(path="spike2_sm_80.cubin").get_function("raw_diode")`, or `cuModuleLoadData` through any driver binding. I have not tried either (no driver here).

## 2. Entry points and argument layouts

Every kernel computes its element index as `blockIdx.x * blockDim.x + threadIdx.x` (it reads `blockDim` at run time, so any block size works; 256 was the design value) and returns if the index is `>= len`. One-dimensional grid of `ceil(len / block)` blocks. Pointers are 64-bit device addresses; `u32` arrays are 4-byte; everything else is `f64` or `u64`.

| Entry | Arguments, in order | Semantics of thread `t` |
|---|---|---|
| `axpb_zip` | Gompute spec-layer layout (not hand-written; read the `.param` list in the PTX) | `out[t] = a[t]*b[t] + gmin` |
| `raw_diode` | `v*`, `is*`, `out*`, `len u64`, `vt f64`, `gmin f64`, `vcrit f64` | `out = is*(exp(min(v,vcrit)/vt) - 1) + gmin*v`; f64 `exp` is inline and table-driven |
| `raw_mos` | 8 input columns `vd vg vs vb w l vth0 kp`, 12 output columns `id gm gds gmb qg qd qs qb cgg cgd cgs cgb`, then `len u64`, `vt n lambda cox` as f64 (25 parameters) | A toy smooth MOSFET with `exp`, `log1p`, `sqrt`, 10 divisions. Not a validated model |
| `raw_mos_block` | One 200-byte by-value struct `{ in:[8]u64, out:[12]u64, len:u64, p:{vt,n,lambda,cox} }` | Same body. Only tests whether a by-value block launches (toolchain lane's T1) |
| `raw_assemble` | `vals* f64`, `src* f64`, `ptr* u32`, `idx* u32`, `len u64` | `vals[t] = sum over q in [ptr[t], ptr[t+1]) of src[idx[q]]` (pull-style assembly, one thread per matrix slot) |
| `raw_sptrsv_level` | `x*`, `b*`, `lval* f64`, `lcol* u32`, `lptr* u32`, `rows* u32`, `dinv* f64`, `len u64` | `r = rows[t]; x[r] = (b[r] - sum_q lval[q]*x[lcol[q]]) * dinv[r]`, q over `[lptr[r], lptr[r+1])`. One launch is one level |
| `raw_sptrsv_level_mrhs` | the same eight, then `nl u64` | `lane = t % nl; r = rows[t / nl]`; `x` and `b` hold `nl` lanes side by side: `x[r*nl + lane]`. The factor (`lval`, `lcol`, `lptr`, `dinv`) is shared. `len` = rows in the level times `nl` |
| `raw_refactor_pairs` | `v* f64`, `dst* u32`, `src* u32`, `mul* u32`, `len u64`, `nl u64` | `lane = t % nl; p = t / nl; v[dst[p]*nl+lane] -= v[mul[p]*nl+lane] * v[src[p]*nl+lane]`. Every lane owns its values; lanes of one nonzero are adjacent. `len` = pairs times `nl`. Within one launch no `dst` may equal another pair's `dst`, `src` or `mul` |

Caveat, **measured here**: `t / nl` and `t % nl` with a run-time `nl` cost a software integer division on the card; `raw_refactor_pairs` is 151 machine instructions for 2 FP64 operations. If you write your own version in CUDA C, take the lane from `blockIdx.y` or a shift. Report which you used.

Arithmetic is unfused on purpose: the PTX has `mul.rn.f64` and `sub.rn.f64`, and **`ptxas` keeps them as one DMUL and one DADD** (measured here by differential assembly; the same pair without `.rn` becomes one DFMA). So the card's output of `raw_refactor_pairs`, `raw_sptrsv_level*` and `raw_assemble` must equal, bit for bit, a NumPy loop that does the same operations in the same order. That equality is measurement G5 below.

## 3. Static facts you can rely on (measured here with `ptxas`, sm_80 / sm_89 / sm_90)

- Lowering per PTX operation: `add`, `sub`, `mul` (f64) 1 instruction each; `fma` 1; **`div.rn.f64` 22 to 23 instructions, 8 of them on the FP64 pipe (7 DFMA, 1 DMUL)**; `sqrt.rn.f64` 26 to 30 with 8 on the pipe; `rcp.rn.f64` 16 to 17 with 5; `min.f64` 8. Each of `div`, `sqrt`, `rcp` also has one shared out-of-line slow path per kernel.
- Per entry on sm_80 (all paths, padding removed): `raw_diode` 245 instructions, 63 on the FP64 pipe, 4 global loads (2 are table reads), 1 store. `raw_mos` 760, 255, 10 loads, 12 stores. `axpb_zip` 24, 2, 2, 1. `raw_assemble` 90. `raw_sptrsv_level` 306 (the assembler unrolls the row loop by 4 and again). sm_90 is 4 to 9% longer.
- Registers per thread: 50 to 52 for `raw_mos`, 12 for `axpb_zip` (r3 PTX, same body).

CPU times of the same bodies here (Xeon, 2.3 GHz nominal, AVX-512, one thread, **measured here**, shared machine): `axpb` 0.13 to 0.27 ns per element in L1 and 1.6 ns from DRAM; diode 4.4 ns scalar, 1.7 ns at width 4; toy MOS 33 ns scalar, 14 ns at width 4 in L1 and 18 ns from DRAM.

## 4. Measurements, ordered by verdicts decided

Expected values are hand roofline arithmetic from datasheet rates (A100: 9.7 TFLOPS FP64 = 4.85e12 FP64 instructions/s, 1.9 to 2.0 TB/s; H100 SXM: 34 TFLOPS = 1.7e13, 3.35 TB/s; RTX 4060 laptop, ESpice-measured: 207 GFLOP/s FP64 = 1.0e11 instructions/s, 272 GB/s nominal). All **argued** unless marked.

| # | Measurement | Kernel | Expected | Claims it decides |
|---|---|---|---|---|
| G1 | Microbenchmarks: FP64 and FP32 multiply-add rate with all SMs busy; streaming copy from HBM (>= 1 GiB); the same copy on a working set of 8 to 32 MB repeated inside one kernel (L2-resident); empty launch with a spinning and with a blocking wait | your own CUDA C; `axpb_zip` at `len` 1e8 gives the HBM point (24 B per element) | A100: 9.7 and 19.5 TFLOPS; HBM 1.6 to 1.9 TB/s, so `axpb` at 0.013 to 0.015 ns per element; **L2 rate unknown** (ESpice assumes 4.5 TB/s on an A100); launch 2 to 8 µs | Every roofline term. The L2 rate alone moves the LU row of the win table and the lane count (r3: memory binds 51% of counted kernel time) |
| G2 | Batched refactor against lanes: `nl` = 1, 2, 4, 8, 16, 64, 256 at pairs per launch P = 1e3, 1e4, 1e5, 1e6, random `src`/`mul` in a value array of 1e6 nonzeros, `dst` a permutation slice. Report µs per launch and ps per pair-lane | `raw_refactor_pairs` | Time per launch = max(launch floor, P x nl x B / rate). B per pair-lane: 8 B if the source and multiplier stay cached (ESpice's assumption), 32 B if all three values and the store reach HBM, more if each random 8-byte read costs a 32-byte sector. A100: 4 to 17 ps per pair-lane from HBM, FP64 floor 0.4 ps. **Prediction to test: with adjacent lanes, nl = 1 to 4 costs nearly the same per pair on random indices (one 32-byte sector holds 4 lanes), then linear.** Free lanes = launch floor x rate / (B x P): about 190 x (1e4 / P) at 8 B, 5 µs, A100 | "Free lanes per chain" (low). B2, B6 kill line (64 lanes above 4x one lane), ESpice G9, the ensemble cells |
| G3 | Shared factor, many right-hand sides: same sweep of `nl`, rows per level 1e3 to 1e6, 16 and 64 entries per row | `raw_sptrsv_level_mrhs` against `raw_sptrsv_level` | Traffic per pair-lane is 8 B of `x` plus 12 B of shared factor divided by nl; A100 from HBM about 4 ps per pair-lane against a 0.4 ps FP64 floor. **Stays memory-bound by about 10x at every nl**; only an L1- or L2-resident `x` changes it | "A shared factor becomes FP64-bound" (low); B2 and B4 solve rates |
| G4 | Device evaluation throughput and single-thread latency: `len` = 1, 32, 1,024, 32,768, 1e6, 1e7; subtract the empty-launch time | `raw_mos`, `raw_diode` | Asymptote on A100: memory-bound, 160 B per element, about 0.09 to 0.12 ns per element (`raw_mos`); H100 about 0.05 to 0.07; RTX 4060: FP64-pipe-bound, about 2 to 3 ns. One thread: about 600 executed instructions at 4 to 8 cycles, 1.7 to 3.5 µs on an A100, that is **50 to 100x this Xeon's scalar 33 ns, 100 to 250x a 5 GHz laptop core** | "A GPU thread is about 120x slower" (medium); the instance break-even; whether evaluation is byte-bound on H2 |
| G5 | Bitwise oracle: card output against a NumPy loop in the same operation order (refactor, solve, assembly) and against the width-1 host for `raw_diode`, `raw_mos` (reference vectors will be in `oracle_*.npz`, section 5) | all | Equal bits. If `raw_mos` differs only where `div` or `sqrt` is involved, report it: it would mean the card's software division is not correctly rounded | Toolchain lane's unverified item (JIT leaves `.rn` unfused); planner rule H4; T1 (`raw_mos_block` loads at all) |
| G6 | Level-scheduled solve depth: one launch per level against a single CPU thread, for a chain of L levels of R rows | `raw_sptrsv_level` | Launch-bound: 3 to 8 µs per level whatever R is below about 1e5 rows. A factor with 1,085 to 2,974 levels costs 3 to 24 ms per triangle | The chain-step field (0.85 µs is ESpice's in-kernel figure; a launch per level is 4 to 9x worse); F1 / X1 / L1 value |
| G7 | Same-host CPU baseline: the CPU bench of section 5 on the rented host, at 1 thread and at all cores | `spike2` binary | Unknown. Needed because every H2 ratio so far divides by an 8-P-core laptop | Whether each H2 cell survives its own host; server-CPU scaling |
| G8 to G12 | r3's measurements 2, 6, 7, 9, 10 (ESpice's 20 recorded decks with the CUPTI trace, ESpice's M0 triple, `arp_leval_bsim4va`, native against emulated DGEMM, two cards) | ESpice itself | `/home/claude/work/r3/hardware/REPORT.md` section 3 | The ESpice-model cells of the win table. They need ESpice built with CUDA; do them only if that build is cheap |

If only three fit: G1, G2, G4 (with G5 checked on the way, it costs nothing).

## 5. Delivered since version 1 (version 2)

**Oracle vectors** (inputs and expected outputs from `ptx_interp.py`, a PTX interpreter in IEEE doubles; NumPy `.npz`):

| File | Arrays | Launch |
|---|---|---|
| `oracle_raw_diode.npz` | `v`, `is_`, `vt`, `gmin`, `vcrit`, `out` (1,024 elements) | `raw_diode`, `len` = 1024 |
| `oracle_raw_mos.npz` | `in0`..`in7`, `out0`..`out11`, `vt`, `n`, `lam`, `cox` (1,024) | `raw_mos`, `len` = 1024 |
| `oracle_raw_sptrsv_level.npz` | `x_in`, `b`, `lval`, `lcol`, `lptr`, `rows`, `dinv`, `x_out` (128 rows of 16 entries) | `raw_sptrsv_level`, `len` = 128 |
| `oracle_raw_refactor_pairs.npz` | `v_in`, `dst`, `src`, `mul`, `nl` = 8, `v_out` (128 pairs) | `raw_refactor_pairs`, `len` = 1024 |

The interpreter is bit-equal to NumPy loops for the solve, refactor and assembly kernels, within 2.8e-16 of libm on the `exp` body and 6e-16 on the MOS body. A card that differs from `oracle_raw_mos.npz` in the last bit only on outputs downstream of a divide or square root is still worth reporting.

**Executed counts per element** (replace the hand figures of G4; full table in `ptx_interp_output.txt`):

| Kernel | Machine instructions executed | FP64-pipe slots | Bytes loaded / stored | One-thread cycles (in-order schedule; 4 per instruction; all dependent) |
|---|---|---|---|---|
| `raw_diode` | 93 to 164 | 34 | 16 (+16 table) / 8 | 367; 370 to 650; 536 |
| `raw_mos` | 418 to 595 | 175 | 64 (+16 table) / 96 | 1,293; 1,672 to 2,380; 2,169 |
| `raw_sptrsv_level`, per factor entry | 8.25 | 2 | 20 | 76 |
| `raw_refactor_pairs`, per pair-lane | 70 to 109 | 2 | 36 / 8 | 287 |

**Refined expectations.**
- G4, `raw_mos` asymptote: A100 0.100 ns per element (memory; pipe 0.036, issue 0.026); H100 0.058 (memory); RTX 4060 laptop 1.69 (FP64 pipe; memory 0.71). `raw_diode`: 0.015, 0.0086, 0.33. One thread of `raw_mos`: 0.92 to 1.54 µs on an A100, 0.65 to 1.10 µs on an H100, 0.63 to 1.06 µs on a 4060.
- G2, per pair-lane from HBM: A100 0.027 ns, H100 0.016, 4060 0.19 (44 bytes at 83% of nominal).
- G3 and G6: a row of 16 entries is about 1.0 µs of dependent latency on an A100 and a row of 64 about 3.6 µs, so a level costs that or a launch, whichever is larger. Free lanes of the shared-factor solve = level time x rate / (8 B x entries per level): 40 to 140 at 5,000 entries per level, under 10 at 100,000.

**Published curves to compare with G2 and G3** (details and sources in `REPORT.md` 1.1 and 1.2): on an RTX 4090 with cuDSS a 1,354-bus batch went from 5.4 ms at 4 systems to 22.3 ms at 256, while a 25,000-bus batch was linear from 128 to 256; on GTX 1080s a batched FP64 refactor saturated near 2,000 systems; on an A100 the triangular-solve gain over 64 EPYC cores was 4.6 to 6.5x at one right-hand side and 3.7 to 5.2x at 50. cuDSS 0.8.0 uniform batch has a reported 40x cliff between batch 15 and 16 and NaN reports above about 160: avoid it as a baseline or note the version.

**CPU bench for G7** (same bodies; Zig 0.17.1 `ReleaseFast`; dynamically linked, glibc 2.28 or newer):

- `bin_x86_64_v3/bin/spike` (AVX2) and `bin_x86_64_v4/bin/spike` (AVX-512). Not run here beyond the native build.
- `spike [n_big] [reps] [tmax] [first_touch] [ms]`, for example `spike 4194304 5 64 0 100` then `spike 4194304 5 64 1 100`. `tmax` must be a power of two; threads are not pinned. Memory is about 0.3 KB times `n_big`, plus 8 bytes times `n_big` / 2 per thread.
- It prints wall ns per element for seven bodies (`axpb`, `poly`, `diode`, `mos`, `pairs`, `pairs1`, `mrhs`) at widths 1, 4, 8, in three cache regimes, at 1, 2, 4, ... `tmax` threads. `pairs` against `pairs1` is eight adjacent lanes against one; `mrhs` is one shared factor with eight right-hand sides per thread; `first_touch` = 1 lets each thread fault in its own slice.
- Reference values from this machine at load 0.9: `cpu_bench_run1.log`.
