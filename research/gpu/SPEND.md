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

## GPU containers

| # | When (UTC) | GPU | Wall s | Purpose | Result |
|---|---|---|---|---|---|

## Totals
