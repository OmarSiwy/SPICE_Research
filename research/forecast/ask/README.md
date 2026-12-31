# What a typed deck pays for its forecast, and what it gets

26 December 2026, on paper: from the code, a count of instructions and the times of the coverage table. No code was changed. The programs are of 03a13f8a with every model.

A deck that names no thread count waits longer than the same deck with `threads=4`, which is the count it then takes by itself: `logic_10k` 212.9 ms against 167.8 (Ryzen 9 3950X, nobody else at work, 11 turns; the first free on 32
threads, the second held to four cores).

## Where the 45 ms go

- **Into `advise.ask`** (`tools/spice.zig`, `answer`). It weighs one thread against four, for the shipped prices are of a machine with four cores. To do so it makes a run's whole set-up on one thread, the plan and the symbolic step,
  throws it away, and the run makes it again. FC7 says so: a preview "costs a run's set-up".
- **Not into the second build of the circuit.** `threads=4` builds it twice as well: once to count its nodes, once to run it. Reading the deck and one build are 25 of 2,949 million instructions.

`cost.py`, millions of user instructions on one core; a second run with `threads=1` was 1.0000 of the first on every line.

| Deck | Elements | One thread, whole | `ask` | Of the whole |
|---|---|---|---|---|
| `ring_1k` | 974 | 477 | 8 | 1.6% |
| `logic_1k` | 1,055 | 1,487 | 18 | 1.2% |
| `sky_1k` | 1,055 | 3,701 | 23 | 0.6% |
| `drawn_1k` | 1,055 | 4,599 | 26 | 0.6% |
| `mesh_600` | 6,127 | 898 | 50 | 5.5% |
| `digital_pll`, a tenth of its transient | 13,259 | 32,242 | 150 | 0.5% |
| `logic_10k` | 10,453 | 2,949 | 226 | 7.7% |
| `logic_10k_awake` | 10,002 | 4,121 | 64 | 1.6% |
| `sky_10k` | 10,453 | 7,143 | 269 | 3.8% |
| `drawn_10k` | 10,453 | 8,474 | 303 | 3.6% |
| `sram_10k`, 0.3 of it | 10,221 | 1,352 | 157 | 11.6% |
| `smult20`, a tenth | 46,075 | 42,267 | 1,252 | 3.0% |
| `chip2`, a tenth | 40,285 | 41,550 | 523 | 1.3% |
| `layout_100k`, a fiftieth | 412,637 | 46,252 | 6,130 | 13.3% |
| `op_chain_10k`, at rest | 10,002 | 116 | 27 | 23.0% |
| `grid_1m`, at rest | 2,998,401 | 66,483 | 17,395 | 26.2% |
| `power_grid_ibm`, at rest | 3,246,725 | 45,112 | 15,629 | 34.6% |

It grows with the deck and with what the set-up makes: `logic_10k` has 3.5 times the price of `logic_10k_awake` at one size. In time it is about 2 ms at 1,000 elements and one to two seconds on `layout_100k`; those two were
read on a machine at work and say the size alone. **At rest it is dearest**, for there nearly the whole run is set-up: IBM's grid as typed took 24.4 s where `threads=4` took 13.4 and `threads=1` 15.5 (one run each, on a machine at
work, so the size alone again). Both grids are headlines of the final measurement.

**A calibrated machine pays twice.** Where the high end of the forecast passes 2 s, the command reads the machine's own prices and asks again, from the beginning: 478 million on `logic_10k` in place of 226, 630 on `drawn_10k` in place of
303. The first of them runs 0.2 s; the range is wide, so its high end passes 2 s all the same. (On larger decks the count says less: the run itself is then planned by other prices too.)

## What the user gets for it

- **The choice of threads: nothing, for a transient of any length.** `threads.py`, the seconds of `vs-driver` for 120 transients: from 0.1 s on one thread, four are never slower by 5% (52 circuits). Below that they are on 8 of 68, by 10.1 ms at the
  most (`buck_converter`). The better of the two on each would save 16 ms over all 68 together. The times are of a machine with nothing else to do; on a crowded one nobody has looked.
- **At rest there is little either:** 6 of 44 circuits that are no transient are slower by 5% on four, five of them by 0.1 ms at the most. The sixth, `power_grid_ibm.op`, is not firm: 6.6 s on one thread and 8.0 on four, but the three runs on four spread from
  7.3 to 8.9, and in the single runs above four were the quicker. `ask` picks four there.
- **The time told, from 2 s of the middle on.** Below that nothing is printed. `logic_10k` asked for ten times its time was told "between 394 ms and 31 s", with one core allowed.

## Three ways

**A. The second `ask` prices what the first one made.** The machine's prices enter at `plan.place` (`src/session/run/root.zig`, `runLanes`), behind the symbolic step, and `Situation.option` places every option anew from the features that the preview kept.
Small; it takes nothing from anybody and halves the price where a machine is calibrated.

**B. A short run is not asked about.** It takes the count of the engine's own rule (KR7, KR8), and the forecast is made only where the least steps, which `extentOf` knows without a set-up, times the transistors say that the run may be long; a circuit at rest has no steps and needs a rule of its own, by its size. It
gives short runs the whole price back. The bound is a number: it needs a line before its run, and a judge. It hangs on KR8's border: at 10,000 transistors the rule wakes eight free workers, where KR8's own record has four quicker by 7 to
11% on `logic_10k`.

**C. The run goes on from the preview's set-up.** It helps at every length and saves the second build as well, but `run` is cut in two, and the topology and the circuit outlive the forecast. Not priced in lines.

A, B and the border go to the owner as one question; C is left. A and B do nothing for a large circuit at rest on its first forecast; only C, or no forecast there, does.
