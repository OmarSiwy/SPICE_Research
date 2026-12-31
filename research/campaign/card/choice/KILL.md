# Card or processor, chosen by the program: the lines, before the code (30 December 2026)

The owner: the program picks the card or the processor itself, by default, by the hardware that is there, and tells the user how long it will take. The lead's lines, with what I add to make them countable.

**What is built.** One price for both sides, by the same forecast. The processor's is today's (`src/session/forecast`), with folding, sleepers and the held factor. The card's is its own few numbers, read on the card that is there by `circuit-core-calibrate`, once, in at most five seconds, and kept beside the calibration. The card is asked about only where a deck is foretold at all (KR12: 2 million rounds times elements, a transient in it), its folded circuit has a transistor with an image and nothing keeps it off a card (TW13), and the calibration holds a card's rows. It is taken where its price is under 0.8 of the processor's.

**The lines.**

1. **The choice.** At least 30 circuits, a third of them unseen, run on both sides on this machine (four and eight cores, RTX 3070), whole commands, start-up in. The side taken is the faster in 9 of 10. Where it is not, it costs at most 1.2 times the other. No circuit is left out after its run.
2. **The time told.** Taken over the middle told within 1.5 times on the median; inside the range told in 8 of 10. For the side taken, whichever it is.
3. **Nobody else pays.** A machine without a card, or without a card's rows: no library of a driver opened, by `strace`, and the ledger's counts as before. A deck that is not foretold: the same instructions within 1.001.
4. **The calibration.** At most 5 s more on a machine with a card, nothing on one without.
5. **Never a failure.** A card that is gone, held by another program, or without the memory: the processor runs, with a word, the answer as if no card had been asked. Tested with a card's memory filled, with `CUDA_VISIBLE_DEVICES=` and with the rows of a card that is not there.
6. **The accuracy.** Both sides against a careful run (`reltol` 1e-6, a twentieth of the step) on those circuits: the card's error at most 1.05 of the processor's, or under a tenth of `reltol` where that is larger.
7. **The size.** At most 300 lines of `src/` and `tools/` together.

**What is read before the lines are judged.** Which circuits: the eleven decks of `../clocks.py`; ten of the coverage table's transients of over 500 transistors; and ten that nobody has run on a card, taken by a drawn number from `research/kinds/circuits.tsv` after the code is frozen. The drawn numbers and the list are committed before their runs.

**Kills it:** line 1, 3 or 5 missed after one correction of the prices. Lines 2, 4, 6 and 7 go to the lead with their numbers.

## What the list became (30 December, 16:00, after one turn of the known circuits at their own length and before any other run)

- **Who can run.** `main`'s card has one image, `bsim4va_bench`, and no FinFETs. Of `clocks.py`'s eleven decks six are FinFETs or read themselves back, and go nowhere but to the processor: they are no test of a choice and are not counted. `logic_1k_pwl` has a source that `circuit-core` cannot read and went out before its run. 19 known circuits are left.
- **At their own length they judge nothing.** One turn on four cores: the processor was the quicker on 19 of 19, and was taken on 19 of 19. The card's driver takes a quarter of a second to open and most of these runs last less. A program that always took the processor would have passed.
- **So each circuit runs at two lengths,** its own and one at which the processor takes some seconds: ten times the transient, a hundred for circuits under 2,000 transistors, `layout_100k` its own alone. Line 1 is told for both together **and for the long ones alone, and beside it what "always the processor" would have scored.** The lines' numbers stay.
- **The prices may be corrected once, on the known circuits.** The unseen are drawn after that from `research/kinds/circuits.tsv` (BSIM4 with the image, 100 transistors or more, a transient, no known one), by `random.Random(20261230).sample`, both lengths each, and decide.

**The unseen, drawn at b8e4eeeb, before their runs:** pll_1k, sampler_1k_t50, tran_post_200, u_logic_2k, u_ring_0v7, u_sram_500, v_wired_mesh, w_ring_0v9, w_sram_1v1, w_wired_mesh. Drawn from 37 that a card's kernels know and `circuit-core` can read.

- *After the freeze, before any unseen run it could change* (b8e4eeeb to 7a6aa995): `circuit-core` held the card against 0.84 of the processor's time where that had several threads, `circuit-spice` against 0.8. Both have 0.8 now.
- `pll_1k` is 300 ns long as it is; at a hundred times that the processor took 80 s and the card stopped after 234. It runs at ten times. The stop is a find of its own, below.

**Six large ones beside the draw** (30 December, 17:05, before their runs): the ten drawn have at most 2,000 transistors; the processor won all twenty runs and was taken for all twenty, so they show nothing of taking a card rightly. v_logic_5k_x30, v_logic_1v2_x100, w_logic_2k_x50, u_wired_mesh_x100, logic_10k_rail_x30, tran_chain_10k_rail_x20, three turns, code and calibration as they stand.

## What came of it (30 December 2026; Ryzen 9 3950X, four cores, RTX 3070, `judge.py`, ALONE but where it says so)

| Circuits | Right | Always the processor | Dearest wrong one | Taken inside the range told | Off the middle, median |
|---|---|---|---|---|---|
| ten unseen, two lengths each, one turn | **20 of 20** | 20 | none | 20 of 20 | 1.36 |
| six large unseen, long, three turns | 5 of 6 | 5 | 1.02 | 6 of 6 | 1.08 |
| the known nineteen, 36 runs, one turn, after the one correction | 30 of 36 | 28 | 1.33 | 36 of 36 | 1.26 |
| FinFETs through `circuit-spice`, one turn, DISTURBED | 5 of 6 | 4 | 1.60 | 1 of 1 told | 1.32 |
| six of them on 16 cores, two turns, DISTURBED | 3 of 6 | 1 | 1.57 | 6 of 6 | 1.13 |

1. **The choice: holds on the unseen ten, which decide, and says little there:** on none of the twenty was this card the quicker. On all 62 BSIM4 runs on four cores 55 are right (0.89, for 0.9), and the dearest wrong one costs 1.33 (for 1.2). **Every wrong one keeps the processor where the card is quicker; none takes the card wrongly.** The card was taken for both layouts at ten times their length (9.6 s for 11.9, 13.4 for 15.3) and for the layout of FinFETs at four times (11.3 for 16.3).
2. **The time told: holds.**
3. **Nobody else pays: holds.** `LD_DEBUG=files` in place of `strace`: `libcuda` is opened by the run that goes to the card and by no other, with the card's rows or without.
4. **The calibration:** 56 to 59 s with the card, 49 to 52 without: some 7 s for the 5 allowed.
5. **Never a failure: holds.** The FinFET layout, picked for the card: with no card in view and with 7,347 of its 7,859 MB held by another program the processor ran it, with a warning, and its file is byte for byte that of `evaluate=cpu`. *In use:* beside two programs of another agent the card took `digital_pll_use` at ten times its length 24.4 s for 9.6, and the program still picked it; it now asks the driver's monitor first, names the other program as the reason, and the processor runs it, the same bytes again.
6. **The accuracy** was not judged again: no kernel, table or rule of a step is touched here (`../fold/KILL.md` has it).
7. **The size: 306 lines** of code net in `src/` and `tools/`, tests and comments aside: 267 as judged, the rest the question whether the card is in use and the split by image.

**After main's merges** (FinFETs' images, the host's part beside a card; 19:05, one turn, the host's cores DISTURBED). A model without an image is priced as the processor's, all threads. `digital_pll_use` at ten times its length with 100 diodes goes to the card, 7.9 s for 15.5; with 2,000 BSIM3 to the processor, 22.6 for 34.9; the layout and the one of FinFETs to the card as before. The card has the same 3,118 rounds and the same time as before the merges, three pairs in turns, so the table stands.

**The first prices failed.** At ten to a hundred times their length the card was told 15.6 s for 8.3 (`digital_pll_use`). The one correction, on the known circuits: a card's rounds are its own, ten iterations a round at twelve steps and not the host's window's seven; its solve is a share of what the host is told for the same solve, not a price an entry (0.13 to 0.21 on fourteen of eighteen circuits, where a price an entry spread five times); its set-up goes by unknowns; the host's held solve takes 0.42 of its one-thread price on several threads; the reference chain has short wires, for the making of inverses had hidden the rounds.

**0.8 is the right line on these runs.** From the same told and taken times: at 0.9 the 62 give 53 right and one that costs 6.8 times, at 1.0 48 and 11.7.

**What is still wrong, and known.**
- *Circuits on a resistive rail, and a PLL:* `logic_10k_rail` takes the card 6.8 times the processor's time, `tran_chain_10k_rail` 11.7, `pll_1k` 10.8, `crowd` 6; the first two are told 0.87 and 0.96. A solve there takes the card many times the directions, which nothing foretells. Only the line of 0.8 keeps them off, by a tenth.
- *A layout's held solve beyond the shared cache* takes 3.8 times its price (`layout_100k`: 5.3 s told, 9.4 taken), and FinFETs iterate 3.5 times a step for the 2.5 assumed, their held solve twice its price.
- *A card stops for good after 234 s* (`pll_1k` at a hundred times its length) and says no reason; the processor then begins from nothing.

## The lead's word, and the rails (30 December, 19:20)

**Line 1 was missed after the one correction** (0.89 for 0.9, 1.33 for 1.2). The lead took the choice all the same, for one reason: every wrong choice kept the processor, which is what a user has today. 0.8 stays. But two circuits on a resistive supply take the card 6.8 and 11.7 times the processor's time and are told 0.87 and 0.96; the next might be told 0.79.

**What is not counted there.** Not the directions: 14.4 a round with the resistor and 14.3 without on `logic_10k`, 5.6 and 5.6 on `tran_chain_10k`. A direction takes eight to nine times as long, and so does the longest row: 3,861 and 5,001 entries, for at most 130 elsewhere among eighteen circuits but `crowd` (421). One thread of the card walks a row. Behind one resistor the supply is an unknown, and every transistor on it an entry of its row.

**The price has a place for it:** a round's solve is told the longer of its share of the host's solve and 8 us an entry of the longest column, which the pattern has before the run. It moves no price where no row is long, and can only send more to the processor.

**The line:** none of these takes the card where the processor is quicker by more than 1.05; and `digital_pll_use` and `caravel_clocking_use` at ten times their length and the FinFET layout at four times keep it. **Six circuits, named before their runs,** made of known ones by putting their supply behind so many resistors of 0.1 ohm, each for its part of the transistors, with the ratio of card to processor as told before this change:

| Circuit | Resistors | Told before |
|---|---|---|
| `pll_rail1_x10` | 1 | 0.75 |
| `pll_rail8_x10` | 8 | 0.75 |
| `pll_rail32_x10` | 32 | 0.75 |
| `caravel_rail1_x10` | 1 | 0.72 |
| `caravel_rail16_x10` | 16 | 0.72 |
| `logic_5k_rail1_x30` | 1 | 0.88 |

Five of the six would have been given to the card.

**Before their runs (19:45): five of those six are no rails.** Their longest rows have 26 to 32 entries: a layout's transistors hang on the supply nets drawn from it and not on one node, so a resistor before `vdd` changes nothing. They stay in as layouts that should keep the card. **Six real rails are named beside `logic_5k_rail1_x30`:** the same layouts with the body of every p-channel transistor on one of so many well nodes, each behind 10 ohm. All were told 0.72 to 0.76 before this change. Told now, and none has run:

| Circuit | Wells | Told now |
|---|---|---|
| `pll_well1_x10` | 1 | 5.93 |
| `pll_well8_x10` | 8 | 1.21 |
| `pll_well16_x10` | 16 | 0.90 |
| `pll_well24_x10` | 24 | 0.74, takes the card |
| `caravel_well16_x10` | 16 | 0.88 |
| `caravel_well24_x10` | 24 | 0.76, takes the card |
| `logic_5k_rail1_x30` | one supply | 6.81 |

**What came of these seven: the line was missed by one, 1.07 for 1.05.** Seconds, the card free; the processor's cores DISTURBED throughout.

| Circuit | Longest row | Card | Processor | Card over processor | Told | Taken by |
|---|---|---|---|---|---|---|
| `pll_well1_x10` | 2,192 | 53.8 | 15.8 | 3.4 | 5.93 | processor |
| `logic_5k_rail1_x30` | 1,818 | 32.7 | 11.1, and 6.1 as chosen | 3.0 to 5.4 | 6.81 | processor |
| `pll_well8_x10` | 314 | 17.5 | 13.3 | 1.32 | 1.21 | processor |
| `pll_well16_x10` | 191 | 12.6 | 11.8 | 1.07 | 0.90 | processor |
| `caravel_well16_x10` | 234 | 18.0 | 18.0 | 1.00 | 0.88 | processor |
| `pll_well24_x10` | 130 | 11.4 | 12.0 | 0.94 | 0.74 | card |
| `caravel_well24_x10`, four quiet turns | 179 | 17.2 | 16.1 | **1.07** | 0.76 | **card** |

**The longest row comes on top of the rest of the solve and not beside it.** Against the layout without wells a round takes longer by 5 to 9 us for each entry beyond 32, on all six. So the price is the share of the host's solve as it was, and 8 us for each entry of the longest column beyond 32, the most in a layout that the share was held against (26 and 32). The seven are told 1.13, 0.98, 1.15 and 1.03 in place of 0.90, 0.74, 0.88 and 0.76, and every row up to 32 its old price.

**They were looked at for this, so eight others judge it, named before their runs (20:35),** four within 0.02 of the line:

| Circuit | Told |
|---|---|
| `pll_well64_x10` | 0.79, takes the card |
| `caravel_well80_x10` | 0.78, takes the card |
| `caravel_well64_x10` | 0.81 |
| `fin_well64_x4`, the FinFET layout | 0.81 |
| `pll_well48_x10` | 0.83 |
| `fin_well4_x4` | 1.98 |
| `ring_10k_rail6_x10`, a supply in six parts | 2.82 |
| `logic_2k_rail2_x50`, a supply in two | 3.70 |

**What came of the eight: the line holds.** None that the processor wins took the card. The two near ones that take it had three turns, the last two ALONE; the others one or two.

| Circuit | Card, s | Processor, s | Card over processor | Told | Taken by |
|---|---|---|---|---|---|
| `pll_well64_x10` | 10.0 | 11.3 | 0.88 | 0.79 | **card** |
| `caravel_well80_x10` | 14.0 | 15.8 | 0.89 | 0.78 | **card** |
| `caravel_well64_x10` | 17.4 | 16.2 | 1.07 | 0.81 | processor |
| `pll_well48_x10` | 10.2 | 11.2 | 0.91 | 0.83 | processor, which costs 1.10 |
| `fin_well64_x4` | 14.9 | 22.7, and 20.9 as chosen | 0.65 to 0.71 | 0.81 | processor, which costs 1.4 to 1.53 |
| `fin_well4_x4` | 28.5 | 17.0 | 1.68 | 1.98 | processor |
| `ring_10k_rail6_x10` | 3.4 | 1.3 | 2.6 | 2.82 | processor |
| `logic_2k_rail2_x50` | 20.8 | 7.5 | 2.8 | 3.70 | processor |

- **Who gains keeps the card,** two turns on the same program, the host DISTURBED: `digital_pll_use` 9.4 s for 11.0, `caravel_clocking_use` 13.2 as chosen for 19.2, the FinFET layout 11.1 for 13.7; of the five first named that are no rails `pll_rail32` 9.6 for 11.8 and `caravel_rail16` 14.2 for 15.7, with the first form, which told them the same. The other three were run only beside another program on the card, and went to the processor as they then should.
- **The two old rails after cc551c71:** 41.6 s for 5.9 and 58.0 for 5.0, 7.0 and 11.7 times, told 7.15 and 12.07. Its mend of the solve moved neither.
- **Not mended:** a PLL at coarse steps (`pll_1k`, 10.8 times, told 1.04) has no long row; its window gets 1.7 steps a round for the 2.8 to 4.6 of the others.
