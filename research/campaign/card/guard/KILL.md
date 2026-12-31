# A card that takes more than it was told is left again: the lines, before the runs (30 December 2026)

The owner has ruled out a default that makes a run slower. A price can be wrong by ten, as the PLL's was; so where the program took the card by itself, the card's loop counts, and leaves where the counts say that the processor would have been the better choice. The lead: by counts and never by a clock, or the same deck gives other bytes from run to run.

**What is built.** After 16 rounds, and each time the rounds have doubled, `exec.Worth.holds` tells the time again from what was counted since the look before: rounds, directions, steps published. A round's price and a direction's are the card's as told; an iteration's and a step's the processor's. If the rest of the run on the card takes longer than all of it on the processor, the run leaves, the processor begins from nothing, and one line says so. A card asked for by name is never asked.

**Two things that are not as the lead wrote them, and why.**
1. *Both sides are told again.* The FinFET layout publishes 2.5 steps a round as the PLL does, and gains: its steps take 3.5 iterations, on the processor too. Told for the card alone it would leave. So few steps a round mean more iterations a step for both, up to the 3.5 that any circuit of ours has taken; what is beyond that is the card's own.
2. *It leaves at the processor's time and not at 0.8 of it.* The FinFET layout, truly 0.65 to 0.81, is told 0.87 to 0.93 again: at 0.8 it would lose what it gains, against line 2.

**The lines.** `forced`: the same program with the margin of 0.8 set aside, so that the card is taken for all.

1. **No run longer than 1.10 of the processor's time, or 2 s more where it is short,** forced: `pll_1k` at ten times its length, `crowd` at a hundred, and seven that no card has run, named here: `ring_pss_1k_x10`, `logic_1k_t50_x100`, `ring_10k_t100_x40` and `u_logic_2k_t100_x60` with steps coarse beside what happens in them (50 to 100 ps), as the PLL's are; `sense_amp_column_rail1_x10`, `tran_post_2k_rail2_x10` and `u_logic_2k_rail1_x50` on resistive supplies.
2. **The three layouts that gain keep the card, and lose at most 1.01** by being asked.
3. **The same bytes twice,** of a run that stays and of one that leaves; the first are those of the card asked for by name, the second those of `evaluate=cpu`.
4. **What is lost by leaving** at the first look, in seconds and as a share.

**A circuit that turns hard later** has a line by itself and no 1.10. By the rule: it leaves only while the rest on the card is longer than the whole on the processor, so what it loses is what the card has done by the next look, at most twice the rounds of the look before. With the card told at 0.75 of the processor's time and the hard part beginning right behind a look at half the run, that is some 0.4 of the processor's time for the first half and as many rounds again of the hard part: up to about twice the processor's time in all. Later than that it does not pay to leave, and the run ends on the card.

## What came of it (RTX 3070, four cores, `judge.py`; ALONE for the first five of line 1, DISTURBED for the rest)

**1. Holds, by its second clause for six of the nine.** Forced, medians of two turns, four where it says so:

| Circuit | As chosen, s | Processor, s | Longer by | Left at |
|---|---|---|---|---|
| `pll_1k_x10` | 8.37 | 7.44 | 0.93 s, 1.125 | 0.04% of the run, first look |
| `crowd_x100` | 3.99 | 3.50 | 0.49 s, 1.14 | 0.2%, first |
| `ring_pss_1k_x10` | 0.59 | 0.16 | 0.43 s | first |
| `sense_amp_column_rail1_x10` | 3.17 | 1.97 | 1.21 s | first |
| `tran_post_2k_rail2_x10` | 2.97 | 2.08 | 0.89 s | first |
| `logic_1k_t50_x100` | 7.50 | 7.06 | 0.44 s, 1.062 | first |
| `ring_10k_t100_x40` | 1.41 | 0.91 | 0.50 s | 3%, first |
| `u_logic_2k_t100_x60`, four turns | 8.82 | 7.93 | 0.89 s, 1.112 | 0.4%, second look |
| `u_logic_2k_rail1_x50`, four turns | 9.26 | 8.70 | 0.56 s, 1.064 | first |

The rail of `u_logic_2k` missed at first, 2.29 s and 1.27 in two turns beside another project's five cores; the four turns are those that stand.

**2. Holds for the question itself:** this program against the one before it, both choosing, six pairs in turns: 0.995 on `digital_pll_use`, 1.002 on `caravel_clocking_use`, 1.001 on the layout of FinFETs, the same bytes. Against a card asked for by name a chosen run is 1.008, 1.023 and 1.030: that is the weighing of both sides, a second set-up and the monitor's question, and was so before.

**3. Holds:** every deck gave the same bytes in all its turns; who left has those of `evaluate=cpu`, who stayed those of `evaluate=cuda`.

**4. The loss is 0.4 to 1.2 s:** the driver's start, the images, the inverses and 16 rounds, or 32. It is 6 to 14% of runs of 4 to 9 s and most of one that takes 0.2; but no run told so short is offered to a card, whose start alone is more.

**What it does not catch.** With the margin set aside `logic_1k_rc` stays (told 0.90 again, truly 1.23), and `logic_10k` (0.75 to 1.00, truly 1.3): the prices are that coarse. Neither is under 0.8 as told, so neither is ever offered.

**A clock stood in the choice,** and is out: options were compared with their set-up in, which `ask` times, so near 0.8 a deck could have changed sides from run to run. Now by `Option.simulated` alone. `circuit-core run` still learns from its log of runs, as it is meant to; `circuit-spice` keeps none.

**Found on the way: a folded circuit went to the card twice before it gave way,** through `circuit-spice`, whose circuits fold: what fails folded is run once more whole, so that a failure is told of the circuit as it is, and a card that left, was full or stopped went through the same door. A refusal of the card's no longer does (`tests/card_window.zig`). The decks of line 1 ran through `circuit-core`, which folds nothing, so their times are of one attempt.
