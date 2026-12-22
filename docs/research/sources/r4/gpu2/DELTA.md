# DELTA, lane `gpu2` (round 4)

ESpice `development` (a5364cd) built with CUDA (2,058 s, 16 cores, kernels for 9 of 88 models) and ran on A100s (five containers) and one H100, 8 host cores each. Rows: **measured**, its binary; ratios CPU over GPU wall, one host.

## Facts to add or correct

Replace the "not run" row of 2.6:

| Claim | A100 / H100 | Status |
|---|---|---|
| Device-LU floor; thick chain step | 1.25–2.0 ms; 2.0 / 1.6 µs (4060: 1.40) | 1.3–1.5 ms confirmed; 0.85–1.23 µs corrected, follows clock |
| Device LU call, `sram_bsim4_10k` | 11.9–12.1 / 9.5–9.6 ms; 8-lane host 11.5 / 14.0 | 4060 kernels 8.8 ms |
| Evaluation plus LU, that deck | 1.17× / 1.61×; host LU 1.25× / 1.33× | model 1.61–2.66 corrected |
| Transient lanes, 26 devices | 0.74× / 0.80× at 1,024 points; 2.31× / 2.58× at 8,192; crossover 1,560 | model 3.1–4.1 corrected; bytes equal the CPU's |
| BSIM4 lane kernel, 8,192 lanes | 4.4 / 3.2 ms a tick | model 0.8–1.6 corrected; one thread per lane |
| Real BSIM4, GPU thread against core | 113×; break-even 141 instances, PSP103 97 | "120×" confirmed; stand-in 22× and 29–44 refuted |
| First image load; evaluation fixed cost | 3–9 ms with SASS, 14.5 s BSIM4 and 49.5 s PSP103 from PTX; 24 µs | confirmed; 40 µs corrected |
| ESpice's batched refactor, 1k SRAM | 130 ms at 4 lanes, 199 at 64; host 0.58 ms | per-lane replay; no knee to 256 |

## Win-table changes

- Pre-layout single, H2: host at 1k transistors (0.77–0.87×); card at 10k (2.6–2.7×, one deck).
- Pre-layout sweeps, H2: transient lanes from about 1.6k points; 2.3–2.6× at 8,192.
- Post-layout single, H2: evaluation on the card with the LU on the host, 1.2–1.3×; the device LU adds nothing on an A100 (one deck).

## New or changed hooks

- Lane evaluation spreads a lane's instances over threads (floor 2.5 ms a tick).
- Batched refactor reuses the single-circuit device kernels.
- Lane materialization and setup run on the pool (half the wall at 8,192 points).
- Machine file: card identity from the driver API.

## New open decisions

- A device LU for H2 before chains are shortened?

## Confirmed

Driver start 194–370 ms; launch 5.5–9.5 µs; bus 24–27 and 55 GB/s; the device-LU bar, as break-even against 8 lanes.

## Refuted

Evaluation plus LU at 1.5–4.5× on an A100; lanes at 3.1–4.1×; a datacenter card beating a 4060 on ESpice's LU and lane kernels.

## Still unknown

PSP103 and `logic_bsim4_10k` decks; ESpice's lane decks; kernel traces; the lane knee; two cards; H1.
