# SPEND ledger, lane `gpu` (round 4)

Modal workspace `omarsiwy`, environment `Claude`. Times are wall seconds of the Modal container (cold start included where Modal reports it).

## CPU-only containers (cap: about 60 minutes in total, at most 8 cores each)
| # | When (UTC) | What | Wall s | Result |
|---|---|---|---|---|
| c0 | 17:02 | image build `im-eCgAMjusZdPPZjIQpaCgbB` (nvidia/cuda:13.0.2-devel-ubuntu24.04 + numpy scipy cvxopt pymetis) | 169 | built |
| c1 | 17:10 | prep: nvcc compile, patterns, factor caches (app `r4gpu-prep`, fc-01MA7MGPQEZ7PAH114P62971Y1) | about 60 | patterns and caches written; nvcc failed (one error); result blob unreadable from the tool sandbox |
| c2 | 17:11 | compile retry with log on the volume (app `r4gpu-cpu`) | 10 | same nvcc error read: `cudaDeviceProp::clockRate` removed in CUDA 13 |

## GPU containers (caps: L4 15 min, A100 40 min, H100 20 min)
| # | When (UTC) | GPU | Wall s | Purpose | Data? |
|---|---|---|---|---|---|
| g1 | 17:13 to 17:16 | A100-80GB (PCIe, driver 620.70.10) | 134 in the function; about 188 from spawn to end | Tier A part 1: driver start, launch latency, FMA rates, copy/read against size (stride bug found afterwards, see g2), transfers, chains, lanes on sram1k, logic1k, sram10k, logic10k | yes (raw/a100_p1.log); bandwidth rows above the L2 size discarded |
| g2 | 17:20 to 17:22 | A100-80GB (this container: SXM4, driver 620.70.10) | 88 in the function; about 130 from spawn to end | Tier A part 2: bandwidth with corrected stride, asic100k single lane, solves on four factors, device stand-in, DGEMM native / emulated / INT8 | yes (raw/a100_p2.log); emulated DGEMM rows discarded (16-bit test data), asic100k lane sweep cut by my own time cap |
| g3 | 17:26 to 17:28 | A100-80GB (SXM4) | 115 in the function; about 150 from spawn to end | Tier A part 3: DGEMM with full-mantissa data (native, eager, performant), lane sweep on asic100k, solves at 16,384 right-hand sides | yes (raw/a100_p3.log) |
| g4 | 17:30 to 17:34 | H100 (`H100!`, "H100 80GB HBM3", driver 620.70.10) | 207 in the function; about 250 from spawn to end | Tier A complete in one call | yes (raw/h100_full.log) |
| g5 | 17:34 to 17:40 | L4 (driver 620.70.10) | 295 in the function; about 340 from spawn to end | Tier A complete in one call (W and n trimmed by the script's own time caps) | yes (raw/l4_full.log) |

GPU totals (spawn to end, cold starts included, upper estimates): A100 about 470 s (7.8 min of 40), H100 about 250 s (4.2 min of 20), L4 about 340 s (5.7 min of 15). No GPU call failed; no retries.
| g6 | 17:41 to 17:42 | A100-80GB (this container: PCIe) | 33 in the function; about 75 from spawn to end | DGEMM again with full-mantissa data and a checksum (g3 had run the older binary: the volume commit of the rebuilt binary had not reached the GPU container) | yes (raw/a100_p4.log) |

Revised GPU totals: A100 about 545 s (9.1 min of 40), H100 about 250 s (4.2 min of 20), L4 about 340 s (5.7 min of 15).

## Reconciliation against `modal app list` (container clock, UTC)

GPU apps, creation to stop (each includes a CPU compile step of 9 to 15 s where one preceded the GPU call): A100 17:13:57 to 17:16:26, 17:20:42 to 17:22:34, 17:25:51 to 17:28:06, 17:41:40 to 17:42:19 (435 s in all, 7.3 min of 40); H100 17:29:58 to 17:33:45 (227 s, 3.8 min of 20); L4 17:34:50 to 17:39:53 (303 s, 5.1 min of 15). The per-call figures in the table above were upper estimates made before this list was read.

CPU-only containers after c2:
| # | When (UTC) | What | Wall s | Result |
|---|---|---|---|---|
| c3 to c6 | 17:12 to 17:30 | four recompiles after small source patches (stride fix, stand-in resize, DGEMM test data, DGEMM checksum), each inside the app of the GPU call that followed; c3 also rebuilt the factor caches | 9 to 26 each | built |
| c7 | 17:25 to 17:56 | ESpice build attempt (Zig 0.18.0-dev.349 from a mirror, `zig build -Dcuda-arch=sm_80 -Dhip-arch=none`), 8 cores | 1,870 | did not finish; stopped by me; log lost (written only at exit) |
| c8 | 17:53 to 17:57 | ESpice probe with live output: releases, compiler URLs, clone, 170 s of build with process snapshots | 187 | data (releases 0; official compiler URL 404, mirror works; build in its first step) |

CPU total: about 43 minutes of the 60 allowed (image 2.8, prep and compiles about 6, ESpice 31.2 and 3.1).

## End state

`modal app list` at 17:57:46 UTC: all 11 apps started by this lane (`r4gpu-prep`, `r4gpu-cpu` x3, `r4gpu-a100` x5, `r4gpu-h100`, `r4gpu-l4`) are `stopped`. Two were stopped by hand with `modal app stop --yes` (the ESpice attempt and the probe's idle container); the rest stopped on their own. Apps not started by this lane (`modal-mcp-images`, `modal-mcp-transfers`, `gpu-smoke-test`) were not touched. Nothing was deployed; no schedules, no web endpoints, no retries, one GPU container at a time, every GPU function with `timeout` at most 600 s, `restrict_modal_access=True`, `max_containers=1`, `scaledown_window=2`, `single_use_containers=True`.

Left behind on purpose: the volume `r4gpu-data` (about 2.6 GB: sources, patterns, factor caches, the built `bench` binaries, logs) and the cached image `im-eCgAMjusZdPPZjIQpaCgbB`. Delete the volume with `modal volume delete r4gpu-data` when it is no longer wanted.
