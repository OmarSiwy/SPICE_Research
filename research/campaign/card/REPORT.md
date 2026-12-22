# Batch `card`: the shallowest transient, and what it costs on a GPU

State: 2026-12-22, branch `c-card`. **One program has run on a card: BSIM4 alone.** The whole loop is written, compiled for cards and checked on the processor; its time is a price. 11 of the batch's 73 ideas are settled, 62 are not (last section).

## 1. The answer

Newton on a window of W steps needs few rounds, and the coupling between its steps is no floor on a card. Solve all steps at once by GMRES; precondition with the matrix inside small blocks (nodes joined by channels and resistors, supply meshes apart), each walked through time by one thread. No level in space is left. A *wait* is one evaluation of the window or one application of the preconditioner. Stop 1e-3, ngspice's own steps:

| Case | W = 1 | W = 32: rounds + applications | Fewer |
|---|---|---|---|
| `logic_10k` | 2,549 | 23 + 175 = 198 | 12.9x |
| `tran_chain_10k` | 4,630 | 27 + 225 = 252 | 18.4x |
| `sram_10k` | 1,839 | 30 + 174 = 204 | 9.0x |
| `tran_post_2k`, wires | 2,349 | 22 + 104 = 126 | 18.6x |
| `digital_pll`, layout | 7,080 | 44 + 956 = 1,000 | 7.1x |
| `caravel_clocking`, layout | not run | 29 + 381 = 410 | |

Rounds alone, `logic_1k`, exact sweep: 1,180 at W = 1, 78 at W = 128, 76 at 256. Why it stops there was not established.

**Accuracy.** `run.py`: no worse on all nine groups, at most 0.07 of the limit. Not run through it: the layouts, `logic_10k`, `tran_chain_10k`; there the batch's table shows added errors far under 1% of ngspice's total. It takes three things:

- the stop is a share of the start and nothing else. "Or under 0.1 of tolerance" puts `opamp_open` 4,117 times over the limit;
- the published point after the last update (`ce-publish`). Without it 5 of 8 hard cases are over;
- ngspice's own grid. `r5w-W` kept a stale clock past breakpoints and took 421 to 424 steps for 416. Fixed here.

## 2. On a card

| | H100 | A100 | Basis |
|---|---|---|---|
| Straight-line BSIM4, 163,840 a launch | 0.555 ns each | 0.912 | **measured**, line 4 ns; ESpice's kernel about 15 and 21 |
| Its bits against the host | 0 of 76,000 differ | the same | measured |
| Driver start | 260 ms | 152 | measured |
| Loop of `logic_10k` | 23 to 27 ms | 34 to 41 | **price**, from the bytes the written loop moves |

ngspice needs 7.2 s on one EPYC core, so 50x allows 140 ms, and 80 against 16 threads. The price passes both. If it is six times too low, as the processor's was, it is at the edge of the first and over the second. Nothing but a run decides that.

**A single run fails either way**: 260 ms of driver start is over the budget alone. At these prices 50x over one thread needs 3 runs a process on an H100, 2 on an A100. Uploads, parsing and the operating point come on top.

`kernel/loop.cu` takes the testbed's steps and rejections on `logic`, `ring` and `chain` circuits, on two machines. The voltage differences are explained: the threshold used in limiting, and at W = 1 when the step is bounded. It holds circuits of transistors and sources with blocks of at most two unknowns.

## 3. Lines, passed and failed

| Idea | Line | Result |
|---|---|---|
| a constant matrix (`free`) | in all under 2,000 on `logic_1k` | passed: 1,424 at W = 16 |
| `pencil`, `net` | at most 1,200, stop 1e-1 | passed: 862, 889 |
| `block` | at most 711 | **failed: 720.** Drawn at the loosest stop, which hides its gain |
| `block`, second line | at most 0.8 of `net` on both 10k cases | **failed**: 252 against 255 on the chain; 198 against 295 on logic |
| supply mesh cut out | at most 25 applications a round, two layouts | `block` passed: 21.7, 13.1. `net` failed on `digital_pll`: 30.1 |
| signal order in an application | waits under 943 | **failed**: 1,562 at best |
| one mesh matrix for the run | at most 1.2 times the waits | **failed**: 1.38 (`block`, `caravel`), 1.31 (`net`, `pll`); 1.15 (`net`, `caravel`). By price open |
| straight-line BSIM4 | 4 ns | passed |

## 4. What surprised me

- Time was not the hard direction. Leaving it out of the preconditioner is what costs: 33 applications a round on `logic_1k` against 7.
- In six layouts only the two supply meshes join the chip into one block. Every other net has at most 92 unknowns.
- With ESpice's evaluation kernel the plan would have failed on the chain. The kernel decided more than the solver.

## 5. What I distrust

- Every card time but the evaluation. Scattered reads and all other kernels are unmeasured.
- One container a card for run 1; not repeated. The one-command run itself is untested.
- Errors were read against the references of before 14:00; the classes rest on added error, which does not use them except through the 1% share.
- The two layouts have synthetic device values. The largest, 73,000 unknowns, was not tried. (Corrected in the second sitting: this line said there was no ngspice run beside them. There is: 167 steps against 164 of the testbed without any idea and of every window here. They part only in the first 95 ps, where ngspice's deck starts with another first step and a corner at 10 ps, and share 152 time points. The windows keep the testbed's steps.)
- Counts I voided on the way: a stale right side (6 times too many rounds), a wrong fix of the clock (0.28 V), two rows under a name that ran something else. Each was caught by a check against an exact twin, so I would trust a new variant only with such a check.
- Layouts: I called `block` the main line before counting the whole device-free matrix there, which beats it 2.2 times on `digital_pll`.
- `block` was shaped on `logic_1k` and confirmed on others; no circuit was held back as unseen.

## 6. Next, with bounds

1. The loop on a card: one command, $0.85, at most $2.67 (`kernel/modal_cards.py`; lines in `solve.cu`, `loop.cu`).
2. Layouts: the device-free matrix with its steps made independent by a transform, for unequal steps too. Bound: 445 and 472 waits (section 7).
3. Ordered block sweeps with this Krylov correction, jointly with `ci-relax`. Bound: rounds alone, 23 of the 198 waits.
4. Many corners in one launch, and 100,000 transistors: they hide the driver's start. Not written.

## 7. Time inside larger blocks, or left to the Krylov product

Waits at W = 32, stop 1e-3 (`chain.txt`). Line: leaving time out is dead where it costs over 2.5 times.

| Case | Blocks, time kept | out over 8 unknowns | out over 2 | Whole device-free matrix, time kept | without |
|---|---|---|---|---|---|
| `sram_10k` | 201 | 1,125 | 1,125: dead, 5.6x | | |
| `tran_post_2k` | 126 | 813 | 813: dead, 6.5x | 107 | |
| `caravel_clocking` | 410 | 988 | 1,281: dead, 3.1x | 472 | 1,161 |
| `digital_pll` | 1,000 | 1,654 | 2,111: alive, 2.1x | **445** | 1,450 |

So large blocks must be walked through time, or the time coupling removed another way. The device-free matrix is constant in time: with equal steps a transform makes its steps independent (`r1-A8`, which I had closed on cards and reopened). The last column but one is what that could reach. **It also bounds the matrix batch's thinned inverse**, which I did not port: an exact inverse of such a matrix needs 1,161 and 1,450 waits without time, 472 and 445 with it. ngspice's 2.9 and 3.3 s there allow 58 and 65 ms; at a guessed 40 us a wait the first pair is 46 and 58 ms, the second about 19.

## 8. Left

Not judged, 62: B3 B4-f32 CORE-45 CORE-46 CORE-CACHE CORE-DBG CORE-FROWS CORE-LEVEL CORE-PIN ES-ACOMB ES-ARMS ES-BUILD ES-CR ES-DLINE ES-EMIR ES-FAKE ES-G1 ES-G2 ES-G3 ES-G4 ES-G7 ES-G8 ES-G9 ES-H1 ES-H2 ES-H3 ES-HBS ES-HK ES-JG ES-LCONF ES-M0 ES-N4 ES-N8 ES-PAR ES-PRE ES-SSCARD ES-XSTATE F1 F2 R2-ABJ R2-CBG R2-CPLX R2-DSCHUR R2-FP8 R2-IDX R3-55 R3-APPLE R3-H3 R3-HIP R3-T1 R3-Z18 R4-CTR R4-CUDSS R4-K2 R4-K3 R4-K4 R4-LANESET R4-PANEL R4-RES R4-RTX R5-F32 U3.

Of the 199 ideas judged on one path, 182 are still half open. Of the short list sent early, only the coupling in time (`r5w-sweep`, `WIN`, and `r1-A8` without wires) was judged; the other six groups were not.
