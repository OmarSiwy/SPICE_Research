# Models from another compiler beside VerA's: what differs

One line a finding: whose it is, what shows it, a deck or a test anybody can run. Made on 30 December 2026 with the set of commit `45130f38` (56 models, 50 kernels); what an earlier set had
and this one has not is at the end. How it is judged: `judge.py` (whole decks by both), `driver.zig` (`model-clock`), the suites with `-Dcore-models=<folder>`.

## Open

| # | Models | What | Both numbers | Whose, and why |
|---|---|---|---|---|
| 1 | `vcvs`, `cccs`, `ccvs`, `inductor` | A partial of a branch current's row by that very current is declared, and is always zero: `g4,4` of `vcvs` and `cccs`, `g4,4` and `g5,5` of `ccvs`, `g2,2` of `inductor`. The matrix so has a diagonal where there is none; the planner no longer takes such a current out before a held factor, and the elimination has another order | `vcvs` declares 10 outputs, VerA 9. The held factor is refused (`tests/held.zig`, "a voltage and a current that others control leave a circuit its held factor"); 15 of 1,287 decks differ, by at most 1e-10 of Newton's tolerance (`inductor.tank`, `sources.loop`) | The compiler's: `outputs` holds "only entries that can be nonzero" (docs/MODEL_COMPILER.md, section 2). Proof: with that one entry taken out of the texts' lists all 1,287 decks have VerA's bytes and that test passes |
| 2 | all | No `names` and `values` | a deck that prints `@n1[gm]` has it from VerA's and is refused here | The compiler's, not there yet |
