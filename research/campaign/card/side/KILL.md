# Runs of a `.mc` or a `.step` side by side on a card: the lines, before the runs (30 December 2026)

The owner: `.mc` and `.step` of a `.tran` on a card, yes. The record prices it (`run-card`, docs/research/verdicts/05b-ensembles-and-mixed-signal.md): a further run of `digital_pll_use` is some 53 ms on an H100 and 385 on an RTX 3070, 265 of them transistors in double precision, for 150 to 300 on 16 desk cores. So on this desk a card can hardly win, and on a card with full double precision it should win three times or more.

**First the least there is.** Each run keeps its own queue, a stream of the one context, and a deck's runs go side by side on it as they do on the processor: as many as the workers, eight at the most (the queues of work a card has open by default), and only as many as its memory holds by what the first run took. No kernel, table or rule changes, so every run has the bytes it has alone. What it can win is the time a run leaves the card idle or half full: launches, waits, and the latency of chains and long rows, 156 of 275 ms of a layout's run outside its transistors.

1. **The time.** A `.mc` of 16 over `digital_pll_use` and one over `logic_10k` with `evaluate=cuda`: at eight at once at most 0.75 of the time at one at once. In turns, `timed.sh`, four cores and eight.
2. **The bytes.** The same files at 1, 2, 4 and 8 at once.
3. **Memory.** A deck whose runs do not fit eight at a time runs, with fewer; never a refusal that one at a time would not have had.
4. **The choice** (`../choice/KILL.md`) counts a deck's runs one after another. Where eight at once take under 0.75, the price learns it.

**If line 1 fails here** the change goes to the H100 with the paid runs before it is judged: here the card is full of double precision whatever goes beside it. **If it fails there too** it goes out again, and the next step is `run-card` as recorded: a run as one more axis of a launch, one launch for all runs of a round. That is not built before this has been measured.

## What came of it on the RTX 3070 (30 December 2026)

1. **The time: 0.72** (`digital_pll_use`, a `.mc` of 9) **and 0.68** (`logic_10k`, a `.step` of 9) of one at a time on four cores, four at once; 0.71 and 0.97 on eight, eight at once. Medians of three pairs in turns with the build before, equal workers; every group marked DISTURBED by another project. The line of 0.75 at eight at once is met by one of the two. Over the processor 0.75 and 0.90 on four cores, 1.00 and 1.12 on eight. **No speed is claimed for this card.**
2. **The bytes: hold.** Every one of the nine runs has at 2, 4 and 8 at once the bytes of one at a time, on both; two of the sweep's also those of a deck of their own. On `caravel_clocking_use` and `sram_10k` at 1, 2 and 4. At most 5.9e-7 V from the processor, at the same points.
3. **Memory: holds.** With 700 and with 420 MB left free on the card the layout's nine runs end without a refusal, three of them compared and the same bytes. Eight at once took 1.4 GB, one 0.6.
4. **The choice** does not count on it: a deck of several runs stays on the processor unless a card is asked for (CH1).

**For the H100, one command:** `python3 -I research/campaign/card/clocks.py runs <circuit-spice> <folder>`: four decks of 17 runs at 1, 2, 4 and 8 at once and the processor on every core, three turns, the bytes compared. The line there is 1: at most 0.75 at eight at once, or the change goes out again.
