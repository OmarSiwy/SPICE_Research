# Round 6: improve the architecture itself

Owner, 2026-12-22: "I want you to launch research agents that can IMPROVE on this research and find possible improvements. Architecture is always king of performance, that's why I emphasize research >>> any code optimizations for now."

**Does not start until** the research is consolidated, indexed and checked in `circuit-core/docs/research/` (owner, 2026-12-22), and the window study (`r5/window/REPORT.md`) is in and filed there. Every agent's first instruction is `docs/research/INDEX.md`, then the ledger filtered to its lane, then the verdicts it touches; it cites ledger ids and may not repeat a discarded idea without answering its recorded reason. Every agent writes its result back in the same form: source report, ledger rows, and a TAKEN, DISCARDED or OPEN verdict in depth. **Until it ends** no builder starts a new optimisation item.

**The question for every agent:** which *architecture* (the shape of the computation: what is independent of what, what is recomputed, where the sequential chain is) gives the least time, not which code is tighter. An idea counts only if it changes a factor of the cost equation: steps x iterations x evaluations x time per evaluation, plus factor and solve; or the length of the sequential chain; or the size of the batch the hardware sees.

**Lanes (provisional; the ledger decides):**
1. `chain`: shorten the sequential chain. Builds on the window study: every way to make steps and iterations independent, combined; the solve sweep in time; what the theory says is possible for circuits (contraction, forgetting, state that matters).
2. `unknowns`: fewer or better unknowns. Only cells or states that matter, hierarchy and repeated subcircuits, exact elimination, formulations revisited for a machine with spare FLOPS (NA, MNA, charge-oriented, MONA, tableau, state-space, port and wave variables): the earlier verdict judged them by one core's arithmetic, not by independence.
3. `ledger`: every idea marked `never tested` or `closed: argued`, each killed or revived by its cheapest experiment.
4. `outside`: how other fields broke the same chain (weather, molecular dynamics, robotics, graphics, machine learning, control, databases, compilers, logic emulation), and work since 2024.
5. `whole`: two or three complete architectures, designed end to end from the first four lanes' survivors, costed on every case (quiet, busy, large, batch) on 1, 16 and 64 cores and on a card, against today's plan. Runs last.
6. `critic`: tries to kill the winner; independent.

**Decides:** keep today's architecture, extend it, or change it, with the evidence. Then `out/PLAN.md` is rewritten and building resumes.

**Changed 2026-12-22 (owner):** round 6 is now the campaign in `docs/research/CAMPAIGN.md`: every unsettled idea gets a measured verdict on one shared testbed, by cost factor, steps and iterations first. The lanes above become its batches; `whole` and `critic` run at its end.
