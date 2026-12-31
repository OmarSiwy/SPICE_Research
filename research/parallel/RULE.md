# Where the code breaks the rule: what is independent runs in parallel

The owner, 28 December 2026: what is independent runs in parallel, in lanes, then on cores, then on a card; a serial loop over independent items
needs its reason and its number. Found by reading `src/` at 67e62320 and by `alone.py`, which asks what the first of eight threads does alone
(`logs/serial-alone.txt`, `logs/serial-wall.txt`; the program is `unlike-q`, which has UC1, KR13; a loaded machine).

**On eight threads these take as long as on one:** `.pac`, `.pnoise`, `.pss`, `.hb`, `.noise`; `.dc temp` and a deck of several analyses gain a fifth at most.

Gains are bounds, 4, 8 and 16 cores over today's time on eight threads: the serial rest plus the fullest worker's items, no loss for memory or meetings.
"Lines" are guesses. The bytes stay in every row, for no item reads another; where that wants care it is said. Sorted by gain at 8 cores over lines.

| | Loop | Items, and what one costs | Runs on now | Should run on | Gain at 4, 8, 16 | Lines |
|---|---|---|---|---|---|---|
| 1 | `.pss`: a sensitivity column a step, `flow.zig:444` | as many as unknowns (447), 92% of 2.3 s | one core, one right side a solve | lanes of 8 right sides on the step's factor, then cores | `pss_1000` 3.2, 5.2, 7.3; `pss_100` 2.0, 2.4, 2.7 | 30 |
| 2 | `.dc` over `temp` or a resistor, a pass a point, and the outer values of a nested one, `runs.zig:225` | points (166); 1.2 ms (666 transistors), 0.2 (8) | one after the other | cores, as the steps go | `dc_temp` 2.9, 5.2, 8.4 | 40 |
| 3 | `.hb`: transforms and `D q` of each unknown, `balance.zig:371`, `spectral.zig:106,130`, `samples.zig:27` | unknowns (447), three quarters of the run | one core, the transforms without lanes | lanes (`research-balance` has the patch), then cores | `hb_1000` 2.3, 2.9, 3.4 | 25 |
| 4 | `.trannoise`: the instants, `tnoise.zig:112` | 20; 0.08 to 1.6 s each, the later the longer | one after the other, each on small loops over cores: 8.0 s for 19.8 on one, and 9.8 s of the system's | cores, the latest first | `noise_in_time` 1.7, 3.3, 4.2 | 35 |
| 5 | `.pac`, `.pnoise`, `.hbac`, `.hbnoise`: the frequencies, `pac.zig:122`, `pnoise.zig:153`, and the six trial solves of `settle.zig:114` | 41; 0.60 s (1,000 devices), 0.06 (100) | one core | cores, a stretch of frequencies each | 26.4 s of `pac_1000`: 3.2, 5.0, 7.6 | 70 |
| 6 | the first run of a `.step`, `.mc` or set of corners goes alone, `runs.zig:77` | runs | one, then the rest | cores, with the others: since KR13 its circuit is built before | as many values as cores: 2.0; 100 runs 1.04, 1.08, 1.14 (rounds) | 25 |
| 7 | several analyses of one deck, `sched/run.zig:113` | analyses (4) | one after the other while they are fewer than the threads | cores, each a part of them | `several` 2.2 from 4 cores on, where the longest is 0.4 of all | 40 |
| 8 | frequencies of `.noise` and the harmonics' factors of `.hb`: 64 lanes are one piece, `groups.zig:23` | 26 to 101 frequencies; 7 ms each at 100,000 devices | one core under 65 lanes | lanes on cores, by `.ac`'s driver of segments (`ac.zig:186`), which has the filling in it and serves `.sp` too | `noise_100000` 1.12, 1.15, 1.16 | 10, or fewer than today |
| 9 | `.pz`: poles, then zeros, `pz.zig:198` | 2; 3.5 ms (1,000 nodes) | one core | two cores | 1.6 | 35 |
| 10 | the numbers of a text file, `csv.zig:28` and its like | 18 to 45 ns a number; `noise_100000` 14.7 million, 513 ms; a transient with every node 5% | one core | cores, by rows into buffers written in order | `noise_100000` 1.3, 1.35, 1.4 | 40, in `src/text/output`, a frozen copy: the owner's word |
| 11 | runs in equal parts, `runs.zig:125` | runs | cores, parts fixed before | cores, the next run to who is free | measured 1.03 to 1.15 on 16 | 10, written |
| 12 | `.noise`: the sum over the sources, `noise.zig:207` | frequencies x sources, 4 to 18 ns | one core | cores by frequency, the running integral after | `noise_100000` 1.13, 1.16, 1.17 | 30 |
| 13 | cards prepared before the pool is there, `spice.zig:151` | cards; 4 us | the reader's one worker under 2 MB of deck | cores, from some 1,000 cards | 10,444 unlike transistors 1.04 of 0.84 s | 8 |
| 14 | the factor's structure, `symbolic.zig:533` | branches of the elimination tree; 1 us a row | one core; the order beside the tables on two | cores, by branch, joined in the old order | at rest `mesh` 1.55, 1.7, 1.8, a grid of 100,000 1.3, 1.35, 1.4; a long transient nothing | 150 |
| 15 | the searches of a `.step`, `search.zig:208` | steps | one after the other | cores, all their generations in one | four searches 1.04, 1.08, 1.43 (rounds) | 70 |
| 16 | a held factor's filling, branches, own factor and slices, `passive.zig:74`, `branches.zig:40`, `shelf.zig:210`, `slices.zig:171` | rows (153,020); 0.79 of 13.0 s in all | one core, beside loops that are shared | cores, by the parts of the tree that is there | `layout2n` 1.03, 1.06, 1.09 | 130; a row's sums must keep their order |

`.sens` by an element's value (`sens.zig:229`) comes after `sens-rows` of `research/small`, which leaves some 13 us an item at 10,000 resistors: then
ten lines, 8 times on 8 cores. `.ac` with several sources and `.sp` with several ports factor one matrix once a source (`ac.zig:111`): one factor and
as many right sides is work saved, not work shared, 1.2 times with four ports on one core. The reader has no `.alter`.

**Decided, 29 December 2026** ([KR19](../../docs/DECISIONS.md)), by the clock on four cores, a gain under 1.5 being too little. **2, built:** 2.16 and 1.99 on an op-amp over temperature and a resistor, 1.61 and 1.49 on a clock tree and a kit's deck. **6, built:** a transient at
three corners 1.92, at four 1.89, at eight 1.44, at five 1.00. **7, closed:** 1.00 on an op-amp's five analyses, of which the transient is nine tenths, and 0.84 on the clock tree. **11, built** ([KR20](../../docs/DECISIONS.md)), first closed by mistake: a search with 22 sizes 1.48, with its ways
thinking side by side 1.69, a frequency stepped by decades 1.32, nothing slower. **15, closed on four cores:** 1.22 at the most with 5 sizes, for each search has its cores busy; on sixteen a search uses six of them, so that four at once could gain up to 2.6.

**What to know before building.** (a) Lanes first, then cores: rows 1, 3 and 5 stand on the same transforms and solves. (b) `research-balance` makes rows 1 and 5
smaller by better methods: shooting without a matrix from 300 unknowns up, one space of directions for all frequencies. The second makes the
frequencies wait for each other; a stretch of them a worker, each with a space of its own, keeps both. (c) Row 5 takes some 90 MB a worker with 1,000 devices.
(d) Threads that are given and not used are not free: `.dc temp` burns 0.60 s of processor on eight for 0.20 on one, for a helper looks for work a
millisecond before it sleeps. (e) A run beside another ([section 2](README.md#2-many-runs-of-one-circuit)) comes before row 11.

**Too small to hand out, or not independent** (a meeting is 1 us with helpers awake, 0.5 to 1 ms before they have begun):

| Loop | Its number |
|---|---|
| sources at a time, stamping them, the clocks of a step | some 10 ns a source, a handful of sources |
| `.meas` cards | one look over the points each, 1 to 5 us |
| `.four` | 10 harmonics over a period's points, 0.2 ms an output (est.) |
| the Monte Carlo's table, the search's next points | under 1 us a run of 290; 25 us a generation |
| names of a noise's sources | 70 ns each, 3 ms for 41,000 |
| ranking a deck's names, putting elements, their variation | 25, 7 and 5 ns a line: 19 ms of 412,641 lines, whose run takes a minute |
| supplies, the graph of waves, places in the pattern | 20 to 45 ns a device, 2 to 4 ms at 100,000; the first two are walks that wait for themselves |
| gains of controlled sources in `.sens` | one element's evaluation each, under 1 us |
| minimum degree | each pivot waits for the last: 381 ms at 153,020 nodes, beside the tables on a second core already |
| the first points of a sweep's pieces, `dc.zig` `walk` | each starts from the one before, on purpose (ST13) |
| steps, iterates, directions of a Krylov space | wait for the last one: [the map](README.md#1-the-map-what-waits-for-what) and [section 4](README.md#4-one-transient-wider) |

**First:** 1 to 5, the periodic analyses and the sweeps by passes. They are what a user waits for in seconds to minutes with eight cores idle, some 200 lines
in all, and none touches the transient. Then 6 and 7, which halve the commonest decks of corners and of several analyses.
