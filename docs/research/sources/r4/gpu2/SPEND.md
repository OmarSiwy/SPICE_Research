# SPEND ledger, lane `gpu2` (round 4)

Modal workspace `omarsiwy`, environment `Claude`. Wall seconds are container wall time. One line per container.

| # | When (UTC) | Type | Wall s | Purpose | Data? |
|---|---|---|---|---|---|
| c1 | 18:07:40 to 19:00:32 | CPU sandbox `sb-01MA7QSX33H063TTPPBVYSWH5Q` (app `r4gpu2-build`), 16 cores (hard limit 16), 64 GiB requested, limit 3,600 s | 3,172 | Build attempt 1, the only one: ESpice `development` (a5364cd) with CUDA. `espice-main` built in 2,058 s, `espice-instr` (`-Dlu-instrument=true`) in a further 584 s. Also deck generation and the CPU-backend validation runs. Terminated by me when the cache snapshot was on the volume | yes: two binaries, 23 decks, validation logs, build log |
| g1 | 18:54:13 to 18:56:58 | GPU function, A100-80GB (card: A100-SXM4-80GB, driver 620.70.10), 8 cores, app `r4gpu2-a100` (ephemeral) | 165 (162 in the container) | `espice calibrate`; 1k decks; lane decks at 1,024 to 8,192 points, both backends | yes (`raw/a100_1.log`). The call is listed as failed: the function returned its log as a value, which a restricted function may not upload; the log on the volume is whole |
| g2 | 18:57:51 to 19:00:51 | GPU function, A100-80GB (same card), 8 cores | 180 (177 in the container) | 10k decks and `sram_bsim4_10k` with device LU and with host LU, both backends | yes (`raw/a100_2.log`) |
| g3 | 19:01:23 to 19:08:10 | GPU function, A100-80GB (this container: A100 80GB PCIe, driver 620.70.10), 8 cores | 407 (405 in the container) | `espice calibrate` again; device-LU bench (`espice-instr`) on four decks; lane phases at four sizes; `.step` lanes on the 1k SRAM deck at 1 to 256 rows | yes (`raw/a100_3.log`). The 10k SRAM lane sweep and the last stage were cut by the script's own budget |
| g4 | 19:10:03 to 19:13:47 | GPU function, A100-80GB (this container: A100-SXM4-80GB on a slower host), 8 cores | 224 (221 in the container) | `espice calibrate` a third time; `logic_bsim4_1k`; the lane deck at 16,384 points | yes (`raw/a100_4.log`); an extra CPU run of `sram_bsim4_10k` and `chain4k_mos1` were cut by the script's own budget |
| g5 | 19:14:26 to 19:19:35 | GPU function, `H100!` (card: H100 80GB HBM3, driver 620.70.10), 8 cores, app `r4gpu2-h100` (ephemeral) | 309 (300 in the script) | `espice calibrate` (first JIT from PTX); lane decks at 1,024 and 8,192; `prechain_bsim4_10k`; `sram_bsim4_10k` with device and host LU; device-LU bench; two 1k decks | yes (`raw/h100_1.log`) |
| g6 | 19:20:42 to 19:21:04 | GPU function, A100-80GB (A100-SXM4-80GB, a fourth container), 8 cores | 24 (20 in the script) | `espice calibrate` once more with a writable cache root, so the calibration file itself (the rows at 1, 64, 1,024 and 16,384 instances) could be read back | yes (`raw/a100_5.log`) |

## Totals against the limits

By `modal app list` (creation to stop of each app, which includes the cold start):

- CPU build: one sandbox, 18:07:40 to 19:00:32, 3,172 s (52.9 min of the 60 allowed for one attempt; 16 cores). The second attempt was not used.
- A100: 18:54:12 to 18:57:01, 18:57:50 to 19:00:59, 19:01:21 to 19:08:12, 19:10:01 to 19:13:50, 19:20:40 to 19:21:07: 169 + 189 + 411 + 229 + 27 = 1,025 s, 17.1 min of 20. Five calls, none retried, one container at a time.
- H100: 19:14:25 to 19:19:34, 309 s, 5.2 min of 8. One call.
- Every GPU function: `timeout` 150 to 480 s, `restrict_modal_access=True`, `retries=0`, `max_containers=1`, `scaledown_window=2`, `single_use_containers=True`, ephemeral app run detached. Nothing deployed, no schedule, no endpoint.
- About 20 calls of the tool's own short sandbox (each a few seconds to 90 s) launched, polled and read logs; they created nothing else.

## End state

`modal app list` at 19:22:08 UTC: 16 apps. The seven started by this lane (`r4gpu2-a100` x5, `r4gpu2-h100`, `r4gpu2-build`) are `stopped` with 0 tasks. `r4gpu2-build` held only the sandbox; it was created by lookup, so it showed `deployed` with no function until I stopped it with `modal app stop` at 19:21:59. The seven `r4gpu-*` apps of the first lane are `stopped`. `modal-mcp-images` and `modal-mcp-transfers` (`deployed`, not mine) were not touched.

Left on the volume `r4gpu-data`, all under `gpu2/` (3.4 GB; nothing of the first lane was changed): `bin/espice-main` and `bin/espice-instr` (194 MB each), `cache.tar` (the Zig caches, 3.1 GB: a rebuild resumes from it), `dl/zig.tar.xz`, `decks/` (24 decks), `logs/` (build logs), `out/` (raw logs, one calibration file), `measure.py`, `build.sh`, `nvcache/` (the driver's JIT cache from the H100 run). Delete with `modal volume rm -r r4gpu-data gpu2` when no longer wanted.
