# Round 7, letter b: the card

## 1. Raw ideas (written before judging any; field in brackets)

1. **Ghost run.** A crude copy of the circuit runs first, every transistor a tiny table made on the card from the real model; its waveform and steps are the guess for the whole transient, which the real model then corrects everywhere at once. [weather: a coarse forecast steers the fine one]
2. **Family.** 100 corners: run one, start the other 99 on its waveform, all steps at once. [genomics: align reads to a reference, store differences]
3. **Yesterday's run.** The card keeps the last answer of the session; after an edit only what the edit reaches is wrong, and the old waveform is the guess. [compilers: incremental builds]
4. **Resident engine.** One process owns the card for days; a "simulation" is a message to it. [databases]
5. **Bend the ghost.** Each round adds the real model's defect to the crude model and solves the crude nonlinear circuit again, not a linear one. [optics: space mapping of a coarse design model]
6. **Local clocks.** Each block walks its own time in its own thread with table devices; the threads exchange waveforms through a ring of versions. [discrete event: time warp, rollback]
7. **Two tables a transistor type.** Four cards of a circuit tabulated finely once a run; no compiled model on the card at all. [graphics: textures]
8. **One kernel for the whole loop.** Threads never leave the card; barriers inside a persistent kernel replace launches. [GPU rendering engines]
9. **Bet on the grid.** Several step sequences run side by side, the first whose tests pass wins. [processors: speculative execution]
10. **Bet on damping.** Each round solves the linear system once and tries eight lengths of the update at once, one evaluation each, per block the best kept. [line search in machine learning]
11. **Time as pixels.** Solve on a dense uniform grid, no step control at all, publish ngspice's points by reading. [video]
12. **Edges as objects.** Store a waveform as flat pieces and edges from a small library; the unknowns are which edge and when. [vector graphics]
13. **Same gate, same moment.** Thousands of inverters see the same edge shifted in time; solve one, correct the rest. [crystallography: repeated cells]
14. **Hash of the input edge.** A cache on the card from (cell type, input waveform, load) to output waveform, filled as the run goes. [web caches]
15. **Residual only.** Never build a matrix on the card: the Jacobian times a vector from two evaluations, since evaluation is the cheapest thing there. [fluid dynamics]
16. **The matrix of a week ago.** Slopes kept from the last run of the session, currents always new. [aircraft control: gain schedules]
17. **Two ends.** Run from the operating points of both logic states and meet in the middle at each corner of the clock. [bidirectional search]
18. **Settled ends first.** A pulse's flat parts are operating points: solve all of them at once first, then the edges between them, each on its own. [multiple shooting, architecture of clocked logic]
19. **Edge farm.** With 18, every edge of the whole run is an independent short transient; run them as lanes and repair those whose start moved. [parallel tempering]
20. **Majority of precisions.** Whole transient in f16 or f32 first, on a card without f64. [mixed-precision training]
21. **Mesh by its few shapes.** The supply mesh answers in 20 shapes; keep them, solve cells on the card, mesh as 20 numbers a step. [structural dynamics: modes]
22. **Wait-free mesh.** Cells use the mesh voltage of the last round for ever, and only the truncation test knows. [stock exchange: stale quotes]
23. **Sort by activity.** Each round compacts devices and steps that still move; the settled ones leave the card's work list. [particle simulation]
24. **A round without a host.** The step rule itself runs as a scan on the card, so no round waits for a host. [stream compaction]
25. **Learn the first update.** The run's own rounds train a tiny linear map from (last two updates) to the next, per block. [recommender systems]
26. **Answer first, proof later.** Publish the ghost with an error bar at once, replace it by the proven answer behind it. [progressive JPEG]
27. **Many circuits, one shape.** Pack unrelated small circuits into one window; launches are shared by strangers. [ride sharing]
28. **Sweep the last bit of time.** Overlap the front of round n+1 with the back of round n: evaluation of far steps starts before the near ones are tested. [CPU pipelines]
29. **The waveform is a picture.** Compress all node waveforms to a few hundred shapes across nodes; Newton in shapes only, then one full correction. [video codecs]
30. **Ask only what is plotted.** The answer consists of the watched nodes; others need only the accuracy that the watched ones feel, weighted by an adjoint. [goal-oriented finite elements]

## 2. Eight, with bounds

Bounds and first kills were drafted while the runs of section 3 were out; A, B and C have their results there.

Prices are H100, plain GMRES on both sides, low end to high end of `round7/count.py`. "Today" is the window at its best width.

**A. The ghost** (1, 7, 11, 20, 24). Every transistor becomes a table made on the card from the model itself. The blocks walk the whole run on it in one pass, each in one thread, in even steps, deciding nothing; ngspice's step rule is then read off the waveform. The real model corrects all steps at once until ngspice's tests hold.
*Wall:* waits, and the window's wrongly guessed steps; card, any circuit with short blocks. *Bound:* on `logic_10k` launches and waits are 7.8 of today's 22 ms and evaluation 3.8; at 2 rounds they would be 0.8 and 1.1. *Must be true:* blocks are short in signal order. *Accuracy:* nothing of the ghost stays in the answer, and a step that fails the truncation test is cut; the danger is no end, not a wrong end. *Nearest:* `r5w-pred` (a perfect guess saves 1.2 to 1.8x at widths 8 and 16) and `r5t-C3` (parareal, whose verdict asks for a coarse model at a tenth of the cost). New: guess **and** time grid come from one cheap run, so the width may grow. *Kill:* K1.

**B. The session** (3, 4, 16). The card keeps the last run: waveform, steps, every device's line. After an edit only devices whose terminals moved are evaluated. *Wall:* 260 ms of driver start, and all work outside the edit's reach. *Bound:* the start is paid once; the loop falls to its bytes, 2 to 4 ms on `logic_10k`. *Must be true:* people rerun nearly the same circuit; 320 bytes a transistor and step fit (3.3 GB for 10,000 by 1,000). *Accuracy:* a line is reused only within 0.1 of ngspice's tolerance of where it was made. *Nearest:* `r5s-D11` (warm process): it keeps the program, not the answer. *Kill:* K3.

**C. The family** (2, 13, 27). A hundred corners start from one finished run. *Wall:* work, since 100 circuits fill the card. *Bound:* one evaluation a step at least, against 2.9 to 3.9 at width 4: 3x. *Must be true:* corners stay within an edge of each other. *Accuracy:* as A. *Nearest:* `B2` (one mesh factor for all lanes); this shares the waveform. *Kill:* K2.

**D. Sleeping blocks leave the solve** (23). A block whose right side is under 0.1 of its tolerances drops out of the products until a neighbour wakes it. *Wall:* bytes, the largest part after A: 4.5 of 9.3 ms on `logic_10k`, 11 of 18 on `sram_10k`; processor too. *Bound:* A evaluates 1.7 of the 7 rounds' transistors, so up to 4x of those bytes. *Must be true:* few blocks move at once (5% on `digital_pll_use`). *Accuracy:* what is dropped must be summed and held under the stop. *Nearest:* `cA11-latency`, which skips by voltage before a step; this skips by residual, inside the solve. *Kill:* count block-steps over the threshold in each application; dead over half of all.

**E. A ghost cut in time** (6, 18, 19). The ghost's walk is a chain as long as the run. Flat stretches are operating points: solve those at all quiet times at once, then walk every edge from its own flat start side by side. *Wall:* the walk: 0.3 to 1.1 ms on 10,000 transistors, but 5,000 visits with a supply barrier, 30 ms, on `digital_pll_use`. *Bound:* that part divided by the number of edges at once (10 is a guess). *Must be true:* the state between edges is known from logic, or cheap to guess; false for a free ring. *Accuracy:* only the start changes. *Nearest:* `cA08-ms`. *Kill:* start each stretch from the ghost's own state 20% off; dead if rounds rise by half.

**F. Time by doubling** (17). A block of one or two unknowns walks its steps in a thread, 0.42 us a step and application. Composing its steps in pairs makes 100 in a row into 14. *Wall:* chains: 1.2 of 9.3 ms on `logic_10k`, 3.9 of 14.6 on `race_3k`, and all of it on small circuits. *Bound:* 5x of that part, for twice its bytes. *Must be true:* small blocks. *Accuracy:* products of decaying factors; safe for stable blocks, to be checked on latches. *Nearest:* `r5w-sweep`, which cut the exact sweep of the whole circuit. *Kill:* the answer of the solve must agree to 1e-3 of the stop on `race_3k`.

**G. No host** (8, 28). With A the steps are known and rounds are few: evaluation, assembly and ten products become one kernel with barriers inside. *Wall:* launches: 1.5 of 9.3 ms on `logic_10k`, 2.9 of 14.6 on `race_3k`. *Bound:* those. *Must be true:* a barrier costs under 1 us. *Accuracy:* none. *Nearest:* `ES-GR`, open. *Kill:* one run on a card, 50 barriers timed; dead over 2 us.

**H. The ghost on a processor** (7, 9). Knowing the steps, 16 cores take 16 steps each at once without the wrong guesses that stop the window at width 8. *Wall:* evaluation on 16 cores. *Bound:* 1.7 evaluations a transistor and step at about 0.2 us on `logic_10k`: 340 ms, over 16 cores 22 ms, against 55 now for the whole loop. *Must be true:* the ghost costs under a tenth, by lanes of 8 table reads. *Accuracy:* as A. *Nearest:* `cp-known` (known steps: 1.2 to 1.9x). *Kill:* K1's counts at width 16: dead if evaluations are over 1.5 times one step at a time with replay.

## 3. The three kills, and the patches

Lines (committed first), full readings and failures: [b-kills.md](b-kills.md). Counts are from runners, prices in ms on an H100, low to high; no kernel of this has run on a card.

| | `logic_10k` | `sram_10k` | `race_3k` | `digital_pll_use` |
|---|---|---|---|---|
| Today, best width | 32: 22 to 27, 198 waits | 16: 37 to 54, 264 | 32: 19 to 21, 275 | 8: 311 to 379, 4,603 |
| Today, width 4, work | 3.88 / 31 | 2.91 / 14 | 2.89 / 20 | 3.13 / 21 |
| **Ghost**, best of the line's widths | all: 9 to 12, 46 waits | 128: 17 to 31, 25 | 128: 14 to 17, 100 | 64: 904 to 1,598, 3,441 |
| middle over today's | **0.43** | **0.52** | 0.77 | **3.6** |
| **Family**, best work | 1.45 / 26 | 2.19 / 16 | 3.52 / 79 | 9.34 / 1,041 |
| **Session**, evaluations; price | 0.00; 2.4 to 3.1 | 0.23; 9 to 13 | 0.18; 10 to 11 | 0.01; 412 to 566 |

- **K1, the ghost: dead as a rule for every circuit.** 0.43 and 0.52 of today's window on the two 10,000-transistor blocks, 3.6 times it on the layout, and over the error limit there at width 128. On circuits of short blocks it is the cheapest form counted so far; it needs a new line on unseen ones.
- **K2, the family: dead** on all four. A finished run 5% off starts no better than a crude table.
- **K3, the session: alive.** The line was too kind on the layout: only width 12, run afterwards, beats today's window there (152 to 194).
- **Bending the ghost: dead.** No round saved on three circuits.
- **Patches: worth building on a card.** In my held-inverse window applications fall 1.54x on `digital_pll_use` and 1.47x on `caravel_clocking_use`; the price falls from 325-417 to 254-344 (19%) and from 367-462 to 309-415 (13%).

**Taught.** The window stopped paying at width 32 because its steps were guessed wrongly, not by nature. Newton over all time forgives wrong guesses: latches 1.3 V off closed in 8 rounds. A layout does not pay for rounds but for its solve: 12 applications a round at width 12, 48 at 64. A stop taken as a share of the whole window's residual gets looser as the window grows.

## 4. An engine from nothing, for 50x on a layout

First, how far away that is. ngspice takes 37.0 s on `digital_pll_use` (measured, one thread), so 50x is 740 ms. The best processor loop takes 3.3 s, or 1.9 s on two threads. The card's window with patches is priced at 254 to 344 ms, plus 260 ms of driver start. **On paper a card is already there on a layout as the chip uses it.** On the old deck, where every input toggles, the limit is 65 ms and the price 56 to 66: undecided. So I would build for certainty first and speed second.

**What the priced 254 ms are made of** (`digital_pll_use`, low end): launches 134, waits 25, bytes about 86, evaluation 9. Arithmetic hardly shows. The machine waits for its own orders.

**The engine.**
1. **One process owns the card** and stays. A simulation is a message to it. The start is paid once a day.
2. **One kernel runs the whole loop.** Evaluation, assembly, solve and the step rule are phases between barriers; the host only reads finished points. About 40,000 launches become barriers: at 1 us each, 134 ms become 40. That microsecond is a guess and decides the design, so it is the first thing to measure.
3. **A window of 8 to 12 steps on layouts**, no wider. One held inverse of the wires serves the whole run, patches repair the few hundred rows where transistors have moved, steps are coupled in pairs.
4. **A list of the awake.** 5% of the transistors switch in a step. Evaluation, assembly, patches and products run over lists rebuilt each round. If half the bytes go, 86 ms become 43.
5. **A ghost only where blocks are short**: logic, memories, chains. There the window opens to the whole run. The choice is made from the block sizes before the run.
6. **The last run stays on the card**, lines and all. The next one, a resized gate or a changed load, evaluates what the edit moved.
7. **Exactness is not negotiated anywhere above**: each device's own cells are read, ngspice's Newton and truncation tests decide, the published point is the updated one, and the stop holds step by step.

Points 2 and 4 together would bring the layout to roughly 120 ms, 300x, on paper. Half of that being wrong still leaves 50x with room.

**Order of proof**, each able to stop the next: (a) 50 barriers inside one kernel, timed; dead over 2 us. (b) Patches and the held inverse as real kernels on one snapshot of `digital_pll_use`; dead if over twice the price. (c) Sleeping rows counted per application; dead over half of all. (d) The ghost on ten unseen circuits of short blocks, with a stop a step. Only (a) and (b) need a card.
