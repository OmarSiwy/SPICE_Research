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

## 3. Kill experiments: the lines, written before their runs

Seen before writing them: small cases only (`logic_100`, `logic_1k`, `ring_100`, `sampler_100`, `race_100`), on which the form was chosen and then frozen: table of 0.05 V read by its eight nearest knots, walk in steps of 0.4 of the longest step, two visits a step, one way through the blocks, `rest=0.1`. Program: `testbed/ideas/r7b-whole.cpp`; counts, prices and classes: `round7/count.py` (its header holds the price formula, fixed before the runs). Circuits: `logic_10k`, `sram_10k`, `digital_pll_use`, and `race_3k`, my own: 47 pairs of paths of nearly equal delay race into latches, so that a crude copy lets some fall to the wrong side. Today's window (`r5w-W`, `cg-couple`, `strict=1`, `ce-publish`) runs beside it at its best of widths 16, 32, 64, both by plain GMRES to 1e-3.

- **K1, the ghost** (idea 1; widths 64, 128, all). Dead unless, at its best width and with its walk paid, the middle of its H100 price is at most 0.6 of today's window's on two of the four, over 1.0 on none, and its class is `no worse` on all four. A run without an end is a death.
- **K2, the family** (idea 2; the start is the converged run of the same circuit with 5% more current in every transistor; widths 64, all). A card with 100 circuits is full: only work counts, not waits. Dead unless evaluations a transistor and step **and** applications a step are both at most 0.75 of today's window's at width 4 on two of the four.
- **K3, the session** (idea 3; one transistor resized, the old run and its devices' lines still on the card; widths 64, all). Dead unless it evaluates at most 0.3 of a transistor a step on three of the four and its price is at most half of K1's best on the same three.
- **Bending the ghost** (idea 5) was tried on the small cases first and gives nothing: 7 rounds for 7 on `logic_100`, 3 for 2 on `ring_100`. It runs along on the four for the record; it is dead unless it saves 30% of the rounds on two.
- **Patches** (from letter c; asked for by the coordinator while K1's layout runs were still out). Counted inside the card's own form for a layout (one thinned held inverse, width 12, pairs of steps), with and without, on `digital_pll_use` and `caravel_clocking_use`; set-up and inversion of the patches every round are in the price. Worth building on a card if the middle of the price falls by 10% on both and the class stays `no worse`; closed there under 5% on either; between, said so.
