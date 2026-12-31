# The lines, each written before its code runs and never edited

*The times are those of the commits.* I had written each by guess, 6 to 49 minutes ahead of the clock; they were put right that evening. Of the lines themselves nothing was changed.

Bytes are lines filled from memory, by the processor's counters over the whole process (`perf stat -e r0843:u,r085a:u,rff72:u`, times 64), `layout_rw` on eight workers, main c08d824b against the branch. The counters do not mind other work on the machine.
Instructions are one worker's. "The others": `digital_pll`, `digital_pll_use`, `caravel_clocking`, `logic_10k`, `sram_10k`, `tran_chain_10k`, `ring_1k`, `logic_100`.

## at-once: a transistor that wakes is evaluated in the block that tested it, 30 December 2026, 15:59, before its code

**What it is.** Replay goes over the transistors twice: every block is gathered, tested and carried along; the awake are collected, dealt out evenly, and read again. Of the 616 bytes that the second pass brings for a transistor 320 were in the cache a moment before.
Now a block's awake transistors are evaluated behind its test, as far as they fill whole vectors; what is left over is collected and dealt out as before. The blocks are cut into shares by the work that each had in the last system.
Only for a circuit whose planes do not fit the caches: any other keeps the two passes and its instructions.

**The bound, counted.** 320 bytes for the 44% of transistors that lie in a line with an awake one, 23 MB a system, 75 GB of the run.

**The line.**
1. Bytes from memory at eight workers: at least 40 GB fewer.
2. The same bytes of every answer as main's, at 1, 4, 8 and 16 workers.
3. One worker's instructions at most 1.005 of main's on `layout_rw` and on each of the others.
4. At most 80 lines net in `src/`, tests not counted.

**What came** (30 December 2026, 16:09). **Line 1 fails: 1,224 GB for 1,220.** Lines 2 and 3 were not finished for that; the answer's bytes at eight workers are main's, the patch is 75 lines net. Taken back.
The functions of the second pass bring 77 GB for 108, 31 fewer, and the others as much more. On one group of four cores, with 16 MB of L3, it saves the 22 MB a system that were counted (1.6 ns of the run: 223.5 GB for 230.9); eight workers lie over all four groups here, 64 MB, and what a system reads a second time they have still in L3.
So the bound was wrong: it counted what is read twice, and only what is touched for the first time in a system comes from memory. The next parts are counted by first touches.
The run takes 1,220 GB by these counters today, not the 1,700 of 29 December; 635 of them are evaluation, assembly and step control (`logs/functions.txt`).

## no-copies: a sleeping transistor's iterate and previous point are read from `x`, 30 December 2026, 16:10, before its code

**What it is.** Replay copies the unknowns of every transistor's terminals into columns of its own (32 bytes), tests and carries it from there, and copies them once more as the point its limiter would start from (32 bytes). Both are `x`, 1.2 MB for the whole circuit. At a step's start every previous point is written again, and at its end every column is moved by the step.
Now a block gathers into a few columns of the worker's own, in the first cache; the iterate of the last system is kept once, as a plane of the unknowns; and a previous point is kept only of a transistor that was evaluated, for its limiter may have moved it. One that wakes from sleep takes it from the plane.

**The bound, by first touches.** 64 bytes a transistor and system, 10.4 MB, 34 GB of the run; 80 bytes and step, 13 GB; back come the points of the evaluated and the plane, some 10. So 35 to 40 GB of 1,220, and as many bytes less written back to memory, which these counters do not show.

**The line.** Two runs each in turns, for the solver's bytes move by some 10 GB between runs.
1. Bytes from memory at eight workers: at least 30 GB fewer. (The lead's measure is 40 GB for 80 lines; this is meant to take half of them.)
2. The same bytes of every answer as main's, at 1, 4, 8 and 16 workers.
3. One worker's instructions at most 1.005 of main's on `layout_rw` and on each of the others.
4. At most 40 lines net in `src/`, tests not counted.

**What came** (30 December 2026, 16:49). **Line 1 is missed by a hair as it was written: 29.2 GB fewer on two runs each, 30 asked** (1,171 to 1,142; single runs scatter by 25 to 50 GB with what other jobs leave of the L3). Two measures that repeat better: by function 664 GB of evaluation, assembly and steps become 625, 39 fewer; and six turns of the first 1.6 ns give 124.7 and 119.5 GB, the dearest run without copies cheaper than the cheapest with them. For the lead to judge.
Line 2 holds, at 1, 4, 8 and 16 workers on ten circuits, on `layout_rw` at eight. Line 3 holds: 0.951 to 1.0002 on the ten, 1.0015 on the layout. Line 4 holds: 39 lines net.
A first form kept the previous point of every evaluated transistor and handed it to each that woke: 1.02 of the instructions on `sampler_1k`. Now a point is kept only where a limiter moved it from the iterate.

## laid: the linear plane in the order it is read, and no zeros of it, 30 December 2026, 16:51, before its code

**What it is.** Every assembly adds what the devices give a slot to what the linear elements give it at the step's length, a plane of 1.11 M slots, 8.9 MB. Only 412 thousand of them are a linear element's: the others are zeros that are read all the same, by a list of 4 bytes a slot that says where. 355 thousand are of linear elements alone and are copied into the matrix at every system, though they change with the step's length and not else. And the rows' products read the 412 thousand again, each by a name of 4 bytes, at a line of its own.
Now the tables of a stage that replays have the linear values laid out in the order in which they read them, 3.8 MB, made anew when the step's length changes; a slot without one reads none; and the slots without a device are written then too, and not at every system.
No device's number is touched by this: every transistor's own entries are read in every system as before (O-BA), and what is not written again is the linear elements' alone.

**The bound, by first touches,** MB a system: the plane 8.9, the places 3.0, the names 1.9, the matrix's slots without a device 2.8 go; 3.8 come. 12.8, 42 GB of the run.

**The line.**
1. By function on the whole deck at eight workers, evaluation, assembly and step control together: at least 35 GB fewer than with no-copies; and in six turns of the first 1.6 ns the median at least 3 GB fewer.
2. The same bytes of every answer as main's, at 1, 4, 8 and 16 workers.
3. One worker's instructions at most 1.000 of no-copies' on `layout_rw` and at most 1.005 on each of the others.
4. At most 80 lines net in `src/`, tests not counted.

**What came** (30 December 2026, 17:41). **Line 1 holds by function and not by the sums.** On the whole deck evaluation, assembly and step control bring 577 GB for 625, 48 fewer. In six turns of the first 1.6 ns the median of the sums is 121.6 for 117.2, 4.4 GB more, where at least 3 fewer were asked.
The solver, which this does not touch, brings 46 to 67 GB there with what other jobs leave of the L3, more than the part is worth. By function in three turns: 70.2, 70.4, 73.7 for 74.9, 74.9, 74.7. On four cores with an L3 of their own the sums tell it too, in five turns 220.5 for 224.9 in the median, 13.4 MB a system where 12.8 were counted. For the lead to judge.
Line 2: see the offer. Line 3 holds: 0.9915 on the layout, 0.979 to 1.004 on the ten. Line 4 holds: 73 lines net.
A first form sorted a chunk's slots by whether they have a linear element: it broke up neighbours that one word names, and circuits that repeat themselves took up to 1.012 of the instructions.

## Both parts as offered, 30 December 2026, 18:50

The ledger, run after both, had three kinds over 1.005 that the ten circuits did not show, and the code was mended for them: unlike transistors 1.024 and logic that is mostly awake 1.013 (a bit asked and two columns compared for every transistor; now one flag, and the comparison that `kernel.moved.mark` makes anyway), circuits of a few nodes up to 1.009 (the laid values are one pointer that only a replaying step sets).
One worker's instructions over main's: `layout_rw` 0.973, the whole of it; `digital_pll` 0.981, `digital_pll_use` 0.968, `caravel_clocking` 0.979, `logic_10k` 0.975, `sram_10k` 0.993, `tran_chain_10k` 0.952, `ring_1k` 0.976, `logic_100` 1.000, `mesh_600` 0.999, `sampler_1k` 0.979.
Main's bytes of every answer: those ten and the whole of `layout_rw` at 1, 4, 8 and 16 workers, logic with a line with loss and one without at 1 and 8, every line of the ledger, the corpus.
Bytes from memory of the whole `layout_rw` on one worker 1,709 GB for 1,824. On four cores with an L3 of their own, 1.6 ns in five turns, the median 220.9 for 231.5 GB (one turn of the five beside another program, both arms the same).
Lines in `src/` without tests: 134 together, where the two lines above allow 40 and 80. 44 are no-copies as first mended, the other 90 laid and what the tiny circuits asked for.
Seven whole runs in alternating order, by function (`logs/functions.txt`): evaluation, assembly and steps 670, 681 and 678 GB on main and 568, 583, 579 and 580 on the branch, 99 fewer in the mean; the solver 558, 597 and 569 there and 517, 576, 568 and 554 here, so it does not pay for it; the sums 1,251 and 1,131 GB.
Three earlier runs had shown the solver 50 GB dearer with the change than two of main's. They were taken at other times, and it was the load.
(These seven runs were added at 19:18.)

## The clock, 30 December 2026, 19:21 to 19:36: void

Four pairs on `layout_rw` at eight workers, each in a slot of the whole machine, the order turned from slot to slot (`logs/clocks.txt`). All four DISTURBED by 4 to 12 cores of other work, most of it another project's. Seconds, main then the branch: 124 and 128, 106 and 89, 114 and 100, 112 and 122. **No speed is claimed.** The answers are the same.
By arithmetic alone: 99 to 120 GB at the 33.5 GB/s that eight cores read are 3.0 to 3.6 s of a run of some 90. The quiet measurement decides.

## Which count is of how many workers

| `layout_rw` on main, GB from memory | 29 December, `research/layout-threads` | 30 December, here, c08d824b |
|---|---|---|
| one worker | 1,940 | 1,824 |
| eight workers | 1,770; 1,700 by its model after HF20 | 1,150 to 1,280 in eleven runs, with eight workers free over sixteen cores |

On one worker the two agree: HF20, which came between them, was put at a twentieth of the bytes. At eight they do not, and evaluation, assembly and step control are not why: 726 GB then, 664 to 681 here. It is the solver, 1,030 then and 480 to 600 here.
*Known:* how much L3 the eight have moves it. Held to cores 8 to 15, two caches of 16 MB, main's program brings 1,477 GB, the solver 770 of them; free over the four caches 1,267 and 593 (one run each, `logs/clocks.txt`).
*Not known:* the other 200 to 300 GB. The machine was much fuller on the 29th (a load of 20 to 70 against 8 to 34), which leaves less of the L3, and each of the three counters was read in a run of its own; neither was tried.
So the "51 of 100 s are memory's" of that record are some 36 where eight workers have all four caches.
