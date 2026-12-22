# DELTA, lane `hardware2` (round 4)

## Facts to add or correct
- `ptxas` (PyPI `nvidia-cuda-nvcc-cu12`) assembles Gompute's PTX with no GPU. Explicitly rounded f64 mul and add stay unfused; without `.rn` they fuse. [measured here]
- f64 divide: 22–23 instructions, 8 FP64-pipe slots; sqrt 8; rcp 5. [measured here]
- 2.5 classes: split H0 into laptop and server. Server sockets list 0.46–1.6 TB/s with 12–16 channels (theoretical; AMD white paper), the order of an A100's HBM. [published]
- Lane width 8 over 4: 1.23× on arithmetic, 1.05× on `exp`, 0.91× with scalar `log1p`. [measured here]

## Revised 2.6 rows (G = handed to the `gpu` lane)

| Claim | Confidence | Settles it |
|---|---|---|
| Own-factor free lanes: single digits to tens | shape medium, knee low | G2 |
| Shared factor becomes FP64-bound | refuted, medium-high | G3 |
| Shared-factor solve: 40–140 free lanes at 5,000 entries per level | low | G3 |
| Inverted blocks or partitioned inverse, 2–17× over cuSPARSE | medium-high on FE factors, low on circuit | G6 |
| GPU thread 50–200× slower (second count: 0.9–1.5 µs against 33 ns) | medium-high | G4 |
| Evaluation plus LU 1.5–4.5× | low to medium | decks on card and host |
| Chain step 0.85 µs (PTX schedule: 1.0 µs per 16-entry row) | medium | G6 |
| CPU and card bit-equal | high at assembler | G5 |
| L2 rate | unknown | G1 |

## Win-table changes (64-core host)
- Pre-layout sweeps, H1: CPU lanes (0.33–0.64×); medium.
- Pre-layout sweeps, H2: undecided, 0.5–2.2×; low.
- Post-layout single, H2: undecided, 0.6–2.5×; low.

## New or changed hooks
- K1: two free-lane counts. Own-factor: bytes per pair counted from the kernel (8 column form, 32–44 index stream). Solve: `t_level × rate / (8 × entries per level)`.
- K2: streaming-kernel threads = min(cores, bandwidth / demand).
- K3: one read-only factor copy per NUMA node; first-touch lane blocks.
- K4: build-time kernel census from `ptxas` and a PTX interpreter.
- Planner: lane index from a grid dimension, never integer division (151 instructions for 2 FP64 operations); divide and sqrt priced as 8 slots on H1.
- Machine file: channels, measured stream bandwidth, NUMA nodes, per-kernel lane width, bytes per instance.

## New open decisions
- Reference host for datacenter cards: a server of 32 cores or more?
- Add the `ptxas` wheel to the build environment?

## Confirmed
- Bytes bind on H2: every counted kernel is memory-bound on A100 and H100; toy evaluation is pipe-bound on a 4060.
- ESpice's interleaved lane layout: eight CPU lanes cost 1.2–2.4× one.

## Refuted
- Width 8 as a default.
- Accel-Sim as a no-card route to A100 or H100 (trace-only).
- Round 3's 12.4× not found in the source opened (8.3× and 17.5×).

## Still unknown
- Lane knee, L2 rate, circuit-factor solve gain, LU scaling past 16 threads, BSIM4 bytes per instance, clean thread scaling (machine was loaded).
