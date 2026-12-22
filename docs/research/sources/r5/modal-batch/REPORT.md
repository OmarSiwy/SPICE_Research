# Round 5: the multi-core batch on Modal

Raw output is in `raw/`; `raw/summarise.py` prints the per-pass tables. Values are median [min, max] over passes.

## Host

| Container | CPU | Ran |
|---|---|---|
| 1 | Xeon Platinum 8375C (Ice Lake), AVX-512 | `all.sh`: 3 full passes, a 4th cut off at `front_par` |
| 2 | EPYC 9654 (Zen 4), AVX-512 | `all.sh`, 6 passes |
| 3, 4 | EPYC 9654 | `bsim4_kernel.c` (13 runs at W=8, 3 at W=4); 4 also ran `pipe` on the nearest pair and a corrected "today" model |

- **32 vCPUs act as 32 cores.** A saturating FMA loop slows by at most 1.10 in any pair with CPU 0, and by 1.00 to 1.07 on all 32.
- **`lscpu`'s L3 map is wrong on EPYC.** It reports two L3s of 16 CPUs. By measured latency, CPU 0 shares an L3 with only a few CPUs, sometimes none (73 to 87 ns one way, against mostly 180 to 260).
- **vCPUs move between physical cores.** CPU 0's nearest partner changed between probes seconds apart, so pinning in the guest does not hold a thread on one L3.
- **The pairs asked about.** EPYC: 0 and 1, 0 and 8, 0 and 16 all crossed an L3 in container 2 (170 to 255 ns). Intel: the guest spans two sockets; 0 and 1 shared one in 3 of 4 passes, 0 and 8 in 1 of 4.
- Neither CPU has `cldemote` or `waitpkg`.

## Kill lines

| Line | Needs | Intel | EPYC | Verdict |
|---|---|---|---|---|
| **K1** best spinning barrier, 16 workers | median ≤ 1.0 us, p90 ≤ 2 us | 0.90 [0.85, 0.93]; p90 ≤ 0.98 | 0.90 [0.87, 0.93]; p90 ≤ 1.03 | **lives** |
| **K2 check**: "today" at 16 | about 1x `chain_100`, 2 to 3x `chain_1k` | 0.41x; 2.73x | 0.49x; 3.25x | **fails** |
| **K2** phased, `chain_100` | ≥ 5.9x | 4.71 [4.35, 4.92] | 5.71 [5.20, 5.83] | **undecided** (check failed); would die |
| **K2** phased, `post_200` | ≥ 5x | 6.18 [5.57, 6.44] | 5.89 [5.80, 6.07] | **undecided**; would live |
| **K2** partitioned over phased (R6) | ≥ 1.15x on a `tran_post` case | `post_200` 1.50, `post_2k` 1.99 | 1.47, 1.92 | **undecided**; would live |
| **K3** whole cache lines, `chain_1k` | ≥ 5% | 0.0% [-0.6, 0.3] | -0.7% [-1.3, -0.3] | **dies** |
| **K4** packed copy, CPU 0 to 8 | reader -20%, writer counted | -67 to -83% | -40% at 100 lines, -30% at 550; writer cheaper too | **lives** |
| **K4** prefetch | same | +10 to 22% at 100 lines, 0 to -3% at 550 | +16 to 19%, +4 to 5% | **dies** |
| **K4** `cldemote` | same | no instruction | no instruction | **not tested** |
| **K5** 16 threads on 8 CPUs, yield | < 50 us where spin > 1 ms | 4 to 19 us; spin 8 to 20 ms | 10 to 28 us; spin 5.6 to 11 ms | **lives** |
| **S6** team, best count ≤ 8, `chain_100` | ≤ 9.5 ms | 2.80 [2.71, 2.82] | 2.70 [2.57, 2.73] | **lives** |
| **S6** lockstep against fork at 8, `chain_100` | faster | 1.02x [0.97, 1.05] | 1.07x [1.06, 1.09] | **lives** on EPYC; **undecided** on Intel |
| **S2** `thin_par` n=10994, 16 threads | ≥ 5x | 4.89 [4.46, 5.52] | 4.62 [4.40, 4.73] | **dies** (9 of 10 passes under) |
| **S2** n=1094, 4 threads against 1 | not slower | 1.52x [1.03, 2.05] | 1.00x [0.98, 1.31] | **undecided** on EPYC (2 of 6 slower) |
| **S5** front 320/128, 16 threads | ≥ 5x | 4.13 [4.04, 4.15] | 2.54 [2.03, 2.66] | **dies** |
| **S5** same, 1 thread | ≤ 0.25 ns a pair | 0.07 | 0.07 | **lives** |
| **R4** `pipe` N=100 SEG=10, one L3 | ≥ 1.076x | CPUs 0, 1: 1.06, 1.17, 1.24 | never above 1.07 (12 runs); 0.67 to 0.69 across L3s | **undecided** (no pair stays on one L3); EPYC is under every time |
| **R4** N=50 SEG=0 | ≥ 1.137x | 1.21 to 1.22 | 1.09 to 1.19 | **undecided** |
| **R4** bits | equal | equal | equal | lives |
| **Kernel** check | ≤ 1e-9 | | 3.0e-14 | **lives** |
| **Kernel** one core, better width | ≤ 111 ns | | W=8 80.5 [79.7, 86.2]; W=4 143.4 | **lives** (13.8x under VerA's 1,111) |
| **Kernel** 1,000 transistors, 16 threads | ≤ 12 us | | 12.1 [11.7, 14.1], 4 of 13 runs under | **undecided**, on the line |

Every answer was bitwise equal at every worker count, except `thin_par`'s (about 1e-14, by design).

**On K2.** By its own rule the emulator's other numbers do not count. Likely cause: it forks for a batch that fits one 57-device chunk, where the core uses no helper (`runtime/REPORT.md`, finding 3). After seeing the failure I ran a copy with that rule corrected (`raw/container-4/rb2.diff`): 1.00x on `chain_100`, 2.44x on `chain_1k`, 0.68x on `post_200`, against run-2's 1.0, 2.4 and 0.8 for evaluation. The fix does not touch the phased or partitioned code, hence "would". They were not rerun beside it, and "today" on `chain_1k` varies by container on the same code (3.25x, 2.44x), so K2 needs one rerun with everything in one container.

### The BSIM4 kernel (us an iterate, EPYC, median)

| Threads | W=8: 100 | 200 | 1,000 | W=4: 100 | 200 | 1,000 |
|---|---|---|---|---|---|---|
| 1 | 8.48 | 16.4 | 81.3 | 15.0 | 28.7 | 145 |
| 2 | 7.82 | 14.4 | 47.3 | 8.44 | 15.6 | 74.0 |
| 4 | 3.62 | 9.16 | 36.8 | 4.95 | 12.9 | 56.1 |
| 8 | 2.31 | 3.73 | 21.9 | 2.94 | 4.98 | 31.3 |
| 16 | 2.06 | 2.24 | 12.1 | 3.05 | 3.15 | 16.8 |

At 1,000 transistors and 16 threads, arithmetic is about 5 of the 12 us; the rest is unexplained.

## What it means for the plan

- **R1.** Sub-microsecond barriers are real, but only with pure spinning; spin-then-park costs 0.97 to 1.19 us at its best shape. Yield is a sound fallback when oversubscribed.
- **`tran_chain_100`** should not be planned at 3x from the phased loop alone: no pass reached 5.9x.
- **R6** showed 1.5x and 1.9x over phased, well past its line, if the K2 rerun confirms it.
- **R10 (padding)** is dropped, as the line says. The line does not cover small cases, where whole lines took `chain_100` from 2.2x to 4.5x (Intel) and 4.0x to 4.6x (EPYC).
- **Hand-offs.** Send a packed copy; do not prefetch. The test packed one value a line, the best case.
- **S2 and S5** close at these sizes. A 1500/500 front reached 14.0x (Intel) and 8.5x (EPYC), so large fronts may deserve a new line.
- **R4** loses (0.67x) when its two lanes land on different EPYC L3s, which a guest cannot prevent.
- **S6** lives, but lockstep gains only 7% at 8 workers (EPYC) and takes a third longer than fork at 16 (Intel). Its 740 ns stand-in is nine times the new kernel's cost: re-time before building.

## Spend

| Container | Start (UTC) | Wall |
|---|---|---|
| 1 | 01:54:30 | 170 s, stopped early to save budget for an EPYC host |
| 2 | 01:58:55 | about 315 s |
| 3 | 02:06:47 | 135 s, stopped: my driver picked the wrong partner CPU (kernel runs unaffected) |
| 4 | 02:09:14 | about 152 s |
| **Total** | | **about 772 s of 1,800 s** |

One container at a time, `cpu=(32,32)`, 32 GB, timeouts 400 to 700 s, no GPU, ephemeral apps. `modal app list` shows all four `r5-batch` apps stopped. `r4gpu-data` was not touched; the transferred files remain on `mc-multicore` under `/r5/`. No benchmark failed to build or crashed, and both archives passed their sha256 check in the container.
