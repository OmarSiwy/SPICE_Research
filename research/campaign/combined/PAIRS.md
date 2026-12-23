# Which ideas run together

One row for every pair that touches the same thing. "Seen" names a run of `combined.py` in which both were on; what is only read in the code says so.

| Pair | Meet in | Composes? |
|---|---|---|
| `ce-budget` / `r5t-R1` | `evaluate`, replaced | No: one replay at a time. `ce-budget` is in, `r5t-R1` is the fallback. |
| replay + `ce-certify` | `evaluate` | Yes, replay named first. |
| `ce-certify` + `Y5c`, `mx-incomplete` | what "already solved" means | Not as first written: its proof took a direct solve. Now the solver answers `left_over`: the true residual at the new point, with the exact matrix, put to the solver's own first test (one product and one sweep, both counted). The round is left out only if the solver would do nothing in it. The testbed still solves it and stops if its update is over what the solver leaves. |
| `ce-publish` + `Y5c`, `mx-incomplete` | the last update | Yes. The published point then satisfies the device models' linear equations up to the solver's residual, and the true ones up to that and the models' second-order rest. A direct solve leaves the rest alone. So the stop must be far under Newton's test: `share=1e-5 relative=1` adds nothing that shows; the old stop (0.1 of the test in a norm) is over the limit even with `ce-publish`, 1.2 of it on `logic_10k`. |
| `ce-publish` + `ci-rate` | `accept` | `ci-rate` first; after it, it would read updates of zero (the iterations batch). |
| `ce-early` + `ce-publish` | `accept` | `ce-early` first. |
| `r3-P3` + a replay | partials | Yes: a device evaluated for values keeps its partials, and the replayed model has the same ones, so the matrix and the linear models agree and `ce-certify` still holds. Not as first written: when `r3-P3` sends a point back to be evaluated in full, the replay kept every device there (none had moved) and `ce-certify` took the empty evaluation for a solved system, though the update had been thrown away; its own check stopped the run on `chain_analog`. A point sent back now evaluates every device and is never certified. |
| `r3-P3` + `Y5c`, `mx-incomplete` | what a factor costs | Runs, but pointless: `r3-P3` saves factors of the step's own matrix, and the held factor needs none. Two alternatives, two rows. |
| `ce-certify` + `r5w-W` | rounds of several lanes | It does nothing: a lane is certain only when all lanes before it are. No loss, no gain. |
| `ce-budget` + `r5w-W` | what a device showed | Yes: curvature is kept by lane, a new lane starts from the newest one's. |
| `Y5c`, `mx-incomplete` + `r5w-W` | one solver, many matrices | Yes, but in a row: one held factor a step length serves every lane, and each lane's solve waits for the update of the lane before. The sweep with W right sides at once (9.5 us each in place of 41) cannot be used this way. |
| `cg-couple` + `r5w-W` | `couple` | Yes: the window's whole system by one Krylov method, W right sides a sweep. This is the form for a card. |
| `r5w-W` + `cg-couple`, `by=block`, width 8 | accuracy | **A fault, open:** `latch` is 1.36 of the limit, with and without a replay. Widths 16 and 32 pass, and so does the held form at all three. |
| `ce-publish` + `r5w-W` | what a published lane hands on | Needed: without it the window is up to 13.9 times over the limit (`logic_10k`, the evaluations batch). `strict=1` keeps ngspice's grid. |
| `c-through`, any step rule + the rest | `propose`, `judge`, `bound` | Yes in the code; the row then steps by its own rule and is judged by the total error. Not in the table yet. |
| `ci-relax` + anything above | `transient` | No: it brings its own loop, replay and solver. It is candidate B whole. |
| `ce-budget` + `r5w-W` + `cg-couple` | evaluations of a window | Yes (22 Dec, `logs/window`): the replay takes 85% of the evaluations out on `logic_10k` (5.45 to 0.82 million at width 16; the plain loop makes 0.35), about half on `sram_10k`, two thirds on `digital_pll`; rounds and applications do not move. `latch` at width 8 is 1.36 of the limit with and without it: the window's own fault. |
