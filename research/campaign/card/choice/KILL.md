# Card or processor, chosen by the program: the lines, before the code (30 December 2026)

The owner: the program picks the card or the processor itself, by default, by the hardware that is there, and tells the user how long it will take. The lead's lines, with what I add to make them countable.

**What is built.** One price for both sides, by the same forecast. The processor's is today's (`src/forecast`), with folding, sleepers and the held factor. The card's is its own few numbers, read on the card that is there by `circuit-core-calibrate`, once, in at most five seconds, and kept beside the calibration. The card is asked about only where a deck is foretold at all (KR12: 2 million rounds times elements, a transient in it), its folded circuit has a transistor with an image and nothing keeps it off a card (TW13), and the calibration holds a card's rows. It is taken where its price is under 0.8 of the processor's.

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
