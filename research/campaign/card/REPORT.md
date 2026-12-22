# Batch `card`: the shallowest transient, and what it costs on a GPU

State: 2026-12-22, branch `c-card`. **One program has run on a card: BSIM4 alone.** The whole loop is written, compiled for cards and checked on the processor; its time is a price. Section 7 is the second sitting: layouts.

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

Rounds alone stop falling near 76 on `logic_1k` (W = 128 and 256); why was not established.

**Accuracy.** `run.py`: no worse on all nine groups, at most 0.07 of the limit. `logic_10k`, `tran_chain_10k` and the layouts pass by the same rule (section 7). It takes three things:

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
- In time, pairs of steps do nearly the work of the whole window.

## 5. What I distrust

- Every card time but the evaluation. Scattered reads and all other kernels are unmeasured.
- One container a card for run 1; not repeated. The one-command run itself is untested.
- Layouts have synthetic device values. ngspice's own runs there take 167 steps where the testbed without any idea, and every window, takes 164: they part in the first 95 ps, where ngspice's deck starts differently (the first report wrongly said there was no such run).
- Voided on the way: a stale right side, a wrong fix of the clock, rows of an old program that ignored new switches (the driver now refuses one), prices that read f64 for f32. Each showed only against an exact twin: trust no variant without one.
- `block` was my main line for layouts until the whole matrix was counted: 2.2 times fewer waits on `digital_pll`.
- `block` was shaped on `logic_1k`; only the layout setting was confirmed on an unseen circuit.

## 6. Next, with bounds

1. The loop on a card: one command, $0.85, at most $2.67 (`kernel/modal_cards.py`; lines in `solve.cu`, `loop.cu`).
2. The kernels of section 7, and `mgmt_protect` (73,000 unknowns; ngspice's KLU alone 4,060 s, so 81 s allowed): there the driver's start vanishes. No window was counted at that size: this testbed's own elimination refuses it.
3. Ordered block sweeps with this Krylov correction, jointly with `ci-relax`. Bound: rounds alone, 23 of the 198 waits.
4. Many corners in one launch, and 100,000 transistors: they hide the driver's start. Not written.

## 7. Layouts (second sitting)

**What works:** GMRES over the window, preconditioned by one device-free matrix of the whole circuit, supply mesh included, held for each step length (12 to 18 a run) as a thinned inverse in f32: two sparse products, no levels. Time is coupled only inside **stretches of 2 steps**, all stretches at once.

| Layout | ngspice / 50 | Loop priced on an H100 | Waits | Class |
|---|---|---|---|---|
| `caravel_clocking`, W 12 | 58 ms | **40 to 50 ms: passes** | 45 + 464 | no worse, 0.001 of the limit |
| `digital_pll`, W 8 | 65 ms | **56 to 66 ms: undecided** | 86 + 653 | no worse, 0.015 |
| `gpio_control_block`, W 12, unseen, setting frozen before | not timed | not priced | 52 + 458, 1.22x the exact matrix (line 1.5) | no worse, 0.005 |

The lower price reads rows as laid out; the higher charges scattered reads four times. A100: 54 to 71 and 72 to 91 ms. Set-up is inside (3 to 8 batches, 36 to 39 levels). Still a price: only launches, evaluation and copy rate are measured.

**The driver's start (260 ms) is outside, and is four times these budgets.** One run of a small layout does not make 50x on a card. A kept process does from 15 runs on `caravel_clocking` and 29 on `digital_pll` at the lower prices; at the higher from 31, and never.

**What does not**, at W = 32 against the exact matrix walked through the whole window (445 and 472 waits):

| Form | `digital_pll` | `caravel_clocking` | Line |
|---|---|---|---|
| the chain of 32 itself | 155 ms priced | 132 | 65, 58 ms: **dead** |
| ParaDiag, unequal steps | 733 waits, 154 matrices | 614, 53 | 1.5x and 64: **dead** on the first |
| no time at all | 1,453 | 1,262 | |
| inverse cut after scaling by pivots | | 658 at 240,000 entries | 1.25x at 100,000: **dead** |

The plain cut of `mx-inverse` repaired the last. Letting dropped entries feed nothing further, as it does, gave 1.0 to 2.4 times the applications and no better price.

**`sram_10k`, `tran_post_2k`:** each step's own blocks, in stretches of 4: 349 and 335 waits at W = 12, against 305 and 267 with the whole chain.

**Classes**, by `run.py`'s rule at the default tolerances: `logic_10k` 0.005, `tran_chain_10k` 0.002 of the limit. The layouts are held to ngspice's own distance alone, the stricter half.

## 8. Left

62 of the 73 ideas and 182 half-judged ones went to another batch. Of my short list only the coupling in time (`r1-A8`, `r5w-sweep`, `WIN`) was judged. Open here: the two failed lines of the mesh matrix by price, which section 7 overtakes; the joint test with `ci-relax`; every kernel of section 7.
