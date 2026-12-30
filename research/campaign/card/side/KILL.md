# Runs of a `.mc` or a `.step` side by side on a card: the lines, before the runs (30 December 2026)

The owner: `.mc` and `.step` of a `.tran` on a card, yes. The record prices it (`run-card`, docs/research/verdicts/05b-ensembles-and-mixed-signal.md): a further run of `digital_pll_use` is some 53 ms on an H100 and 385 on an RTX 3070, 265 of them transistors in double precision, for 150 to 300 on 16 desk cores. So on this desk a card can hardly win, and on a card with full double precision it should win three times or more.

**First the least there is.** Each run keeps its own queue, a stream of the one context, and a deck's runs go side by side on it as they do on the processor: as many as the workers, eight at the most (the queues of work a card has open by default), and only as many as its memory holds by what the first run took. No kernel, table or rule changes, so every run has the bytes it has alone. What it can win is the time a run leaves the card idle or half full: launches, waits, and the latency of chains and long rows, 156 of 275 ms of a layout's run outside its transistors.

1. **The time.** A `.mc` of 16 over `digital_pll_use` and one over `logic_10k` with `evaluate=cuda`: at eight at once at most 0.75 of the time at one at once. In turns, `timed.sh`, four cores and eight.
2. **The bytes.** The same files at 1, 2, 4 and 8 at once.
3. **Memory.** A deck whose runs do not fit eight at a time runs, with fewer; never a refusal that one at a time would not have had.
4. **The choice** (`../choice/KILL.md`) counts a deck's runs one after another. Where eight at once take under 0.75, the price learns it.

**If line 1 fails here** the change goes to the H100 with the paid runs before it is judged: here the card is full of double precision whatever goes beside it. **If it fails there too** it goes out again, and the next step is `run-card` as recorded: a run as one more axis of a launch, one launch for all runs of a round. That is not built before this has been measured.
