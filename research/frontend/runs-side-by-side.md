# Monte Carlo's runs side by side: the plan

25 December 2026, written before any code; built the same day (DECISIONS NL27, `src/text/control/runs.zig`), what came out at the end. Step 2 of `monte-carlo.md`.

**What must hold first:** the same bytes at every number of threads, and no more memory than the machine has. The first is so
by the way a number is drawn: it hangs on the seed, the run and the name of what it is for (DECISIONS NL23), and on nothing that
ran before. Measured with today's program: 400 runs in one go on one thread, in one go on four, and as four programs of 100 runs
each (`first=0, 100, 200, 300`) with their tables put behind each other are one file, bit for bit; so for all three decks below.

## What it would give, measured without a line of code

Four programs beside each other on four cores, a quarter of the runs each, are what the work would be. SkyWater's inverters in
a chain, mismatch on; milliseconds, the middle of three, the kit read by each program. The clock: `timed.sh` counted others at 61% of a
core where 60 is its limit, so by its rule this is not a clean time; two series agree within 6%.

| | one thread | four threads, today | four side by side |
|---|---|---|---|
| 10 transistors at rest, 400 runs | 1,341 | 879 | **370** |
| 1,000 transistors at rest, 24 runs | 9,646 | 6,049 | **2,825** |
| 10 transistors, 2 ns, 40 runs | 2,101 | 1,245 | **561** |

So four threads give 1.5 to 1.7 times today, one run after another, and 3.4 to 3.7 side by side. On 16 cores that would be 1,000 runs of
1,000 transistors in about half a minute for four minutes today: an estimate, for four such groups share the memory and 16 were not run.

## What a run takes

The whole program with two runs, the most memory it held:

| Transistors | |
|---|---|
| 10 | 17 MB, most of it the kit |
| 1,000 | 96 MB |
| 10,000 | 767 MB |

About 80 kB a transistor, for with mismatch each has a card of its own. Sixteen runs of 1,000 transistors at once are 1.3 GB, of 10,000 some
12 GB. So the number that run at once is the smaller of the threads and what fits: half the free memory over what the first run took.

## How

`Deck.simulate` walks its passes one by one; the runs of an `.mc` are passes that differ in the draw alone.

1. The first run goes as today, on all threads. It reads every body that is called (`Deck.templates`), which the others then only read, and
   says what a run takes in memory.
2. The rest are handed out run by run to the workers of the pool. Each has a pool of one thread, notes, an arena and a
   `run.Memory` of its own, kept from run to run, and fills a slot of its own with the run's row of the table: its operating point and what is measured.
3. When all are in, the table is put together in the order of the runs, and so are the notes; the same sentence is said once, as today.

Nothing in the core changes. A deck that measures nothing keeps its waves, as today; each worker copies them into its slot.
A circuit so large that only one run fits goes as today.

- **Size:** 80 to 120 lines, most of them moved out of `simulate` (an estimate).
- **Held by:** the same bytes at 1, 3 and 16 threads, for a table and for waves; a run that fails in the middle is left out and named as today.
- **What could spoil it:** something of the deck that is written while a run is built. `Deck.templates` is one. The code has to be read for others
  before it is written, and the test has to run under many threads.
- **On a card:** no use of it. There, runs would be lanes of one batch, which needs `delvto` and `mulu0` as values of an instance
  (`monte-carlo.md`, step 3).

`.step` is the same loop and would gain the same.

## What came out

Built as above in 150 lines (`runs.zig`), the copying of answers in 60. The tables of the three decks are the old program's, bit for bit, at 1, 4 and 16
workers, and in eight repeats at 16. In seconds, all other jobs halted (`timed.sh all`, which marks it DISTURBED: others had 83% of one core of the sixteen, its limit is 60):

Both programs were told `threads=`; before, that was one run after another on so many threads. As a user types it the old one took one thread, some 11 and 26 s for the first
two lines, and so did the new one until `mc-threads`.

| | 4 workers, before | 4, now | 16, before | 16, now |
|---|---|---|---|---|
| 10 transistors at rest, 3,201 runs | 6.6 and 8.3 | 2.8 | 6.3 | **0.75** |
| 1,000 transistors at rest, 65 runs | 16.1 | 6.7 | 14.6 | **2.4** |
| 10 transistors, 2 ns, 321 runs | 8.8 | 4.1 | 9.4 | **1.15** |

Before, sixteen threads were no faster than four. 1,000 runs of 1,000 transistors are now about 35 s for 220 on sixteen, from these times. One worker is as before.
The memory is 33 MB for 10 runs and for 160, where it was 26 and 49. The old program closed with "783 more warnings", the same few counted again at every run; they are said once now.
Not done: runs handed out as they end, for the parts are equal in number; the points of one sweep that take a pass each.
