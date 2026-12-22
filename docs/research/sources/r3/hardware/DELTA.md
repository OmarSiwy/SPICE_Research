# DELTA: hardware

## Facts to add or correct

- "55–263 lanes ride one chain" is the FP64-pipe count. By memory, own-factor lanes are free up to about 4–13 (logic deck) and 20–61 (sram deck) on an A100. *Argued; ESpice M4 plus datasheets.*
- "Flat past 8 threads" was never measured; ESpice's cap is a constant (`04-levers-cpu.md` C6).
- ESpice-model figures: 11 of 20 decks flip inside its 30% error, and host seconds are the laptop's. *Measured here.*
- A100 80 GB PCIe 1,935 GB/s; H200 34 TFLOPS, 4.8 TB/s; B200 37–45 TFLOPS, 8 TB/s; MI300X ratio 2, 5.3 TB/s. *Published.*
- cuBLAS emulation on RTX PRO 6000 Blackwell reads 13x this session, 23x in round 2. Recheck.

## Win-table changes

- Parallel-in-time, H2: B6 becomes a hook (0.8–12x, not 7–57x).
- Post-layout single, H2: "1.1–5.8x; one deck of three decided".
- Pre-layout sweeps: add "against 8 laptop P-cores". On a server host, H1 is CPU lanes and H2 is undecided.

## New or changed hooks

- H1 host-ceiling gate. H2 three-ceiling lane price. H3 lane ranges across cards, shared factors replicated. H4 `oracle_passed` per backend and card.
- Machine file: `l2_bytes`, `l2_rate`, `hbm_rate`, `chain_step_us`, `wave_width`, per-card rows; sockets, memory channels, stream bandwidth, NUMA nodes, LU and evaluation thread-scaling rows. Drop the single free-lane count.
- Rule: price a card only against its own host.

## New open decisions

- HIP before any AMD run. Default: build, never auto-place.
- Reference H0: laptop or server. Default: both in the placement oracle.

## Confirmed

| Claim | Confidence | Settles it |
|---|---|---|
| FP64:FP32 is 64 consumer, 2 datacenter | high | DFMA/FFMA microbenchmark |
| Launch 2–5 µs; bus rates | high | empty launch; pinned copies |
| H2: bytes and depth bind, not flops | high | `ncu` on the refactor |
| Host-bound lanes lose on any card | high | none needed |
| Transient lanes win at 8,192 on A100 | high (3.1–4.1x: medium) | that deck on the card |
| Thread about 120x slower | medium-high | µs at 1 to 16,384 instances |
| Device-LU bars | shape high, constants medium | forced LU call against host threads |
| 1.3–1.5 ms LU floor; 0.85 µs step | medium | ESpice M0 triple |
| Evaluation plus LU 1.5–4.5x | low-medium | three 10k decks on the card |
| Ozaki ratios | consumer high, Hopper medium | native against emulated DGEMM |
| 55–263 free lanes | low | batched refactor, W = 1 to 256 |
| B6 7–57x; shared factor FP64-bound at W of 5 | low | same, plus a multi-right-hand-side solve |
| HIP; Radeon FP64; every L2 rate | unknown | first run on the card |

## Refuted

55–263 as a free-lane count; B6's 7–57x; "a shared factor is FP64-bound at W of 5" (it needs panels of 9–32 columns); H100 lane rates scaled by 3.5 (bandwidth gives 1.64).

## Still unknown

L2 rate of every datacenter card; the split of a chain step; Radeon FP64; the 4060's INT8 rate; CPU lane scaling past 8; all HIP behaviour.
