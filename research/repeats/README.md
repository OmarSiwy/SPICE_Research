# Repeated blocks computed once (28 December 2026)

How much of a circuit, and of a run, is the same numbers again; and what it takes to compute it once. Reasoning and verdicts: `docs/research/verdicts/04a-steps-and-skipping.md`, `rep-*`.

| File | What it does |
|---|---|
| `quotient.py` | partition refinement over a flat circuit: the classes of nodes and elements that a symmetry of the wiring makes equal at all times |
| `folded.py` | writes the circuit with one element a class, `m=` the class's size, and holds its run against the whole one's |
| `refine.c` | the same refinement compiled, with a work list: what it costs |
| `dump.patch`, `states.py` | a program that writes every iterate of a run and who is awake in it; how many transistors stand in equal states, to the bit and within an edge |
| `typed.py` | a coverage deck as a user types it |
| `drawn.py` | the judge of the fold in the core (DECISIONS FO1): drawn arrays of every kind of element, run whole and folded by one program, every column of one against the other |

## The lines, committed before the runs of `folded.py` and `refine.c`

1. **Exact.** Where the refinement leaves at most two thirds of the elements, the folded deck run by the program as it is (`main` 230f9ee8, one core) takes the same number of points as the whole one and lies within 1 uV of it at every saved node at every point. A deck where it does not is judged against a careful run, and the cause is named.
2. **Gain.** On those decks from 1,000 transistors up the instructions fall at least by half of what the elements fall (elements 2.4 times fewer: at least 1.2 times fewer instructions).
3. **Cost.** Compiled, the refinement takes at most 1% of a run's instructions on `logic_10k`, `digital_pll`, `sampler_10k` and `tran_chain_10k`, where it finds nothing.

Missing line 1 closes the whole-circuit form, missing line 3 makes it an option that a deck asks for.

## What came out

Line 1 was missed as worded on 14 of 26 decks, by 1 uV to 40 mV, for two reasons; the eight held against a careful run are no further from it folded than whole; line 2 on `sram_10k`, `clock_tree` and the largest `.ac` and `.dc` decks; line 3 was met. The numbers and the reasons: verdict `rep-fold`. Logs, all of 28 December 2026, `main` 230f9ee8 on one core, instructions and not time:

| Log | Of |
|---|---|
| `logs/classes.txt` | `quotient.py` over the coverage table's dumps but the four largest |
| `logs/folded.txt` | `folded.py`, plain, `apart`, `merge` and `careful`; the netlists alone, without the reading and refining of the whole deck. `tree_odd_<n>` is the suite's clock tree of 6,666 transistors with n loads 1 fF off, `sram_10k_random` the memory with a random bit in each cell |
| `logs/states.txt` | `states.py` over runs of the program with `dump.patch`: rows `awake`, `all` and `rows`, times fewer at each edge |
| `logs/shares.txt` | where the cycles of those runs go, by function |
| `logs/cost.txt` | `refine.c`, a refinement, and `same.c`, finding equal awake states |

Run, with numpy: `python3 typed.py <coverage deck> > x.cir`, then `python3 folded.py <circuit-spice> <folder> x.cir`; `git apply dump.patch`, `zig build safe`, run a deck, `python3 states.py <folder>/repeats.bin`.
