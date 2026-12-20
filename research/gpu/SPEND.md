# SPEND ledger, builder `gpu` (plan phase 6)

Modal workspace `omarsiwy`, environment `Claude`. One line per container. Wall
seconds are the app's creation to stop by `modal app list` where an app exists
(cold start, image pull and failures included), else the container's own clock.

Hard limits (task brief): L4 600 s, A100 1,800 s, H100 900 s of GPU wall in all;
CPU-only build containers at most 16 cores each and about 3,600 s in all; every
GPU function `timeout` at most 600 s, `restrict_modal_access=True`, no retries,
one container, the shortest idle window, ephemeral apps only, nothing deployed.
The volume `r4gpu-data` is not touched; this builder's volume is `gpu6-core`.

## CPU-only containers

| # | When (UTC) | What | Wall s | Result |
|---|---|---|---|---|
| c0 | 2026-12-20 16:24 to 16:25 | transfer sandbox `sb-01MAANKV21ZC2YDMWZW80AZGCV`, started by the tool's `modal-volume-url upload` helper (CPU, the helper's size) | about 60 | the local proxy refused the PUT (HTTP 403); terminated by me. No data |
| c1 | 2026-12-20 22:47:01 to 22:55:57 | build sandbox `sb-01MAAT6X6TRTBSHZX68VXP9KWP`, app `ap-PRxP1FWb7rcX9qzNw2G7AI` (`gpu6-build`), 16 cores, timeout 2,400 s; image build (apt, pip) included. Archive of 84007d94 (sha256 checked) plus `merge.patch` (c7553c8f) = merge commit c0d4a44 | 536 | `BUILD-OK`: ReleaseFast oracle and calibrate after 476 s, Debug oracle after 482 s; the quick host calibration written. The sandbox exited at 22:55:32; the app, left `ephemeral (detached)` with no task, stopped by me at 22:55:57 |

## GPU containers

| # | When (UTC) | GPU | Wall s | Purpose | Result |
|---|---|---|---|---|---|
| g1 | 2026-12-20 22:56:14 to 23:00:25 | L4 | 251 | app `ap-fqitcUkYQXHcu67t9EGmtv` (`gpu6-l4`), call `fc-01MAATQ0G4D9VQHHFPPFZQFKBW`, timeout 420 s, binaries of c0d4a44: oracle (ReleaseFast, Debug), then the calibration | ReleaseFast oracle: 24 of 32 entries passed, then the suite's own download buffer was freed at the wrong alignment in `gather` (a test bug, card-only path; fixed in 4f49412). Debug oracle: `integer overflow` before its first test, then no progress (G6). Stopped by me at 23:00:25 before the calibration, to keep the L4 budget for a rerun |

## Totals
