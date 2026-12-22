# DELTA, lane `gpu` (round 4)

Measured here on rented cards (A100 80 GB, H100, L4) with stand-in kernels, unless marked.

## Facts to add or correct

Replace the table of 2.6:

| Claim | A100 / H100 / L4 | Confidence |
|---|---|---|
| FP64:FP32 | 1:1.99 / 1:1.83 / 1:49 | measured |
| Launch; spin sync; blocking sync (µs) | 1.9–3.6; 7.1–8.0; 31–85 | measured |
| Bus, pinned (GB/s) | 26 / 55 / 13 | measured |
| Stream copy; in-cache copy (TB/s) | 1.66; 4.1–4.6 / 2.96; 6.4–7.4 / 0.24; 2.2 | measured; 4.5 confirmed |
| Lane pair at saturation (ps) | 11.3–12.3 / 5.9–6.7 / 69–76; brief 1.78–3.92 | measured |
| Free lanes | single-call time / (F × price); stand-in knee 120–480 on H2 | rule high; ESpice's count unknown |
| Thread against core | loaded chain 116–171×; device body 22× / 13× / 50× | measured; "120×" is an H1 figure |
| Device break-even, one core | 29–44 / 19–31 / 90–111 instances | medium (stand-in) |
| Shared-factor solve, 16,384 rhs (pairs/s) | rows 1.6–1.8e11 / 2.3–2.9e11; panels, inverted blocks 3.3–4.3e11 / 5.0–6.9e11 | measured |
| Solve, one rhs | card 9–30× slower than a core; inverted blocks 2.0–8.8× faster on the card | measured |
| Exact products over native | 0.04–0.39 / 0.07–0.35 / 1.4–4.9 | measured |
| LU floor, chain step, evaluation plus LU, 8,192-point lanes | not run | unchanged |

Hardware classes: keep three. The machine file carries FP64 rate, stream rate and lane-pair price per card; A100 and H100 differ 1.5–1.9× on bytes, 3.4× on evaluation.

## Win-table changes

- B2 (H2): priced by the rows above; "FP64-bound" removed.
- B3: live on H1 only (3.9–4.9× from n = 2,000 on an L4); dead on A100 and H100.
- B6: hook; its kill line depends on ESpice's single-call time.
- Post-layout single, H2: single-rhs solves stay on the host.

## New or changed hooks

- U1: lanes of one nonzero adjacent in every batched array (8–10× on an A100).
- U2: lane rule max(single-call time, W × F × price).
- U3: solve form by rhs count: host below 4, inverted blocks from 4–16, rows past 16–64; a level costs 16–57 µs.
- Device threshold: 30–70 instances per launch on H2, about 100 on H1.
- No blocking wait per launch.

## New open decisions

- Inverted blocks as the default card solve (rounding class).
- Whether L4-class cards are an H1 target.

## Confirmed

Roofline constants; depth and bytes bind on H2, except device evaluation (flop-bound); inverted blocks shorten solves; card and host refactor agree bit for bit.

## Refuted

1.78–3.92 ps per pair; 1e12 pairs/s with panels; 1.4× exact products on Hopper; "a level costs one launch"; a shared factor being FP64-bound.

## Still unknown (needs ESpice on a card)

ESpice was not built: no release exists, and the build ran 31 minutes on 8 cores unfinished. Open: single-call device-LU time and its 1–256 lane sweep; the M0 triple; the 20 recorded decks under `cuda` and `cpu` on one host; `arp_leval_bsim4va` at 1,024–8,192 points; first JIT; real BSIM4; fronts wider than 454.
