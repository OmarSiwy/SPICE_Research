# The host's part of a card's run

A card's run of `layout_rw` (162,890 extracted transistors, 1,015 steps, `../core/ram128.py`) has the host make 14 held inverses, one after another, while the card stands still: 8.35 of 56.3 s beside an RTX 3070 and 16 cores of a Ryzen 9 3950X, 7.64 of 21.0 s beside an H100. Another 1.96 and 1.92 s are the host's too. The card's own waiting is another page's (`card-wait`).

## What it consists of

One inverse on 16 cores of the desk, milliseconds (`../core/README.md`, section 10; DISTURBED, two turns within 10%):

| Part | ms | Of it |
|---|---|---|
| Factor | 335 to 356 | 85% the elimination up the tree, 8% filling the matrix, 7% a layout for the CPU's sweeps that no card reads |
| Its inverse, by columns | 193 | falls with every core |
| Cutting into pieces and sending | 75 to 81 | one core, pinned memory asked for and given back each time |

Five are wanted before the first round, for five lengths of step. The nine others are renewals, in groups of 1, 1, 2, 1, 2, 1, 1.

The other 1.92 s beside the H100: the symbolic step 0.76, tables 0.46, evaluating at a renewal 0.17, the rest points written down and decisions.

## The ways

| | Way | Would save, RTX 3070 and H100 | Known |
|---|---|---|---|
| A | **The host always has the next inverse in the making.** It starts from the state at round `r` and hands over at round `r + K`, the same `K` on every machine, so that no byte depends on how fast it was; the round waits if it is not done | the nine renewed: 5.4 and 4.9 s | the host stands idle for 46 and 11 s of the runs. **Not known: what an inverse of a state `K` rounds old costs in applications.** Priced before with worn ones, where it gained nothing |
| B | The factor by more cores: its crew is the size that repays the CPU's solves (`crewSize` in `held/root.zig`) | nothing: **out, by reading** | a direction here is priced at 2.6 ms and a core at 4 us of it, so the crew is already the most there are parts for, 16. It takes 531 ms on one core, 340 to 385 on four and no less on sixteen: what stops it is the chain at the tree's top |
| C | No layout for the CPU's sweeps | 0.3 and 0.3 | 7% of the factor |
| D | Cutting by the pool, pinned memory kept | up to 0.8 and 0.8 | 14 times 76 ms, by one core |
| E | The first five at once, a few cores each | 1.5 and 1.4 | estimated from the times on 4 cores |
| F | The renewed ones by sweeps on the card | 5.4 and 4.9 | up to 200 lines; its count is odd (`../core/README.md`, section 10). Only if A fails |

## The line (25 December 2026, before any code)

**Counted first, by a trial outside `src/`.** A goes on if `layout_rw`, with every renewed inverse made of a state `K` rounds old, takes at most 1.03 times its 5,505 applications. `K` must be at least 25, what a making of 0.55 s takes at the H100's 22 ms a round.

Then, in `src/`, it goes in if:

1. `layout_rw` takes at most 0.91 of its time on the RTX 3070 beside 16 cores (51.2 s for 56.3), and at most 1.00 beside 4;
2. the same steps, the word it wrote, and the same bytes from run to run and at 4 and 16 workers;
3. `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k` take at most 1.01 of theirs;
4. at most 80 lines of `src/` for A, and none of C to E costs over 15.

C to E are judged one by one: each stays in only if `layout_rw` is faster with it by the clock.
