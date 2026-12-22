# SPEND ledger, builder `multicore` (FIDELITY.md W14 and W1)

Modal workspace `omarsiwy`, environment `Claude`. One line per container.
App wall is the app's creation to its stop by `modal app list` (cold start,
image pull, failures and the idle app before I stopped it included);
container wall is the sandbox's own clock, from `remote.log`'s first stamp
to its last line or exit, plus the bootstrap's archive check.

Hard limits (task brief): CPU containers only, one at a time, at most 32
physical cores each (`cpu=(32, 32)`), every `timeout` at most 2,400 s, at
most 3 hours (10,800 s) of container wall time in all; ephemeral apps only,
nothing deployed, no retries, no Modal access from inside (a default
Sandbox has none, which is what `restrict_modal_access=True` asks of a
Function); no GPU. The volume `r4gpu-data` is not touched; this builder's
volume is `mc-multicore` (v2).

## Image

| # | When (UTC) | What | Wall s | Result |
|---|---|---|---|---|
| i1 | 2026-12-21, before p1 | `modal-image-build` of `Dockerfile` (ubuntu 24.04, build tools, `ziglang==0.17.1` from PyPI), image `im-ZXa18xJdvQHiJVlnHDhEn4` | 77 | built (gcc 13.3.0) |

## CPU containers

| # | When (UTC) | What | App wall s | Container wall s | Result |
|---|---|---|---|---|---|
| p1 | 2026-12-21 06:59:50 to 07:02:50 | probe sandbox `sb-01MABPCG9DF2ZAHQ75T2HPJN1B`, app `ap-gQ3kaUaXpc72UA1piS9bHk` (`mc-multicore`), VM runtime, `cpu=(32, 32)`, timeout 300 s, phases `host probe`, no archive | 180 | about 20 | AMD EPYC 9654 (Zen 4), 32 vCPUs, AVX-512; sibling pair test, the four models fetched and checked, ngspice reachable |
| r1 | 2026-12-21 07:37:48 to 07:40:37 | run sandbox `sb-01MABRJ0VK9M5F3T7A0EHYRMMS`, app `ap-qB9D8kegdOMu601I7lzgEo`, VM, `cpu=(32, 32)`, timeout 2,400 s, archive of 8e39dfe (sha256 checked), phases `host build siblings pool measure` | 169 | about 10 | host recorded (AMD EPYC 9755, Zen 5), then `FATAL models`: the archive has no `models/` directory and `curl -o` does not make one (fixed in `remote.sh`). App stopped by me |
| r2 | 2026-12-21 07:40:47 to 08:04:45 | run sandbox `sb-01MABRQFM5WKQ6G0MPK2NQ2M43`, app `ap-qnFPr4Zg2DuOqjThrrpquJ`, VM, `cpu=(32, 32)`, timeout 2,400 s, archive of 8e39dfe, phases `host prepare siblings pool calibrate measure` | 1,438 | 1,390 (07:40:48 to 08:03:56) | AMD EPYC 9654. Built in 520 s (ngspice OMP and serial, both drivers, calibrate, pool probe), siblings, pool, calibration (51 s), all 13 cases at 1 to 32 workers, 5 runs each (792 s): `runs/run-2`. Exited 0; app stopped by me |
| r3 | 2026-12-21 08:04:54 to 08:10:13 | run sandbox `sb-01MABT3NDM28EN6Y4JSBR5FRQD`, app `ap-aOvIk0KE6Jp6ubbgisIVrc`, VM, `cpu=(32, 32)`, timeout 2,400 s, phases `host prepare siblings calibrate machine pool measure` | 319 | 275 (08:04:56 to 08:09:31) | EPYC 9654 again: binaries restored, siblings, a second calibration (48 s). The machine phase's file name was overwritten by `models`' loop variable, so the drivers were being built on the archive's machine file again: terminated by me (fixed in `remote.sh`) |
| r4 | 2026-12-21 08:10:22 to 08:40:22 | run sandbox `sb-01MABTDN07DKV5653358GRD1VD`, app `ap-wJHFZw8BGgnINM8PlXi1qu`, VM, `cpu=(32, 32)`, timeout 2,400 s, phases `host prepare siblings calibrate machine pool measure`, `tran_chain_10k` last | 1,800 | 1,792 (08:10:24 to 08:40:16) | EPYC 9654: binaries restored, siblings, a third calibration (74 s), the drivers built again on it (695 s), pool, all 13 cases at 1 to 32 workers, 5 runs each (989 s): `runs/run-4`. Exited 0; the app stopped by itself |

The modal_exec_python and modal_exec_bash calls (uploads, polls, reading the
volume, `modal app list` and `stop`) ran in the Modal tool's own single-use
sandboxes, not in containers of this builder's app, and are not counted.

## Totals

| Kind | Containers | Container wall s | App wall s | Limit s |
|---|---|---|---|---|
| CPU, 32 cores each | p1, r1, r2, r3, r4 | about 20 + 10 + 1,390 + 275 + 1,792 = about 3,490 | 180 + 169 + 1,438 + 319 + 1,800 = 3,906 | 10,800 of container wall |

One container at a time: each was started after the one before had exited
and its app had stopped (`modal app list`). Every sandbox: `cpu=(32, 32)`,
`memory=65536`, timeout at most 2,400 s, VM runtime, an ephemeral app run
detached, no retries, no GPU; nothing deployed or scheduled. `modal app list`
shows every `mc-multicore` app stopped; the two deployed `modal-mcp-*` apps
are not this builder's and were not touched. The volume `r4gpu-data` was not
touched; `mc-multicore` holds the archive (`src/8e39dfe/`), the scripts, the
binaries per CPU (`bin/8e39dfe-<cpu fingerprint>/`), every run's full output
(`out/<run>/`) and the bundles read back (`bundles/`).
