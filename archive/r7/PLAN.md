# Round 7: invention

Owner, 2026-12-22: "Round 7 should be about the agents' pure creativity: can they formulate an architecture that beats the research papers, because we have more general domain knowledge and know our hardware better than these research paper writers."

**Starts after** round 6 is filed in `docs/research/` and checked.

**Stage 1, blind.** Five inventors work alone and do not see each other, any paper, our plan or round 6's winner. Each gets one page, `PROBLEM.md`: the equations a simulator must satisfy, the accuracy contract, what real circuits look like (sizes, activity, structure, counts), and the hardware as measured (76 ns a transistor in lanes of eight, 0.9 us a barrier, cache sizes and rates, card launch cost, rates and break-evens, FP64 ratios). No method is named in it, so nothing anchors them. Each starts from a different place:
1. from the hardware up: what shape of work keeps every unit of 16 AVX-512 cores, or one card, busy?
2. from the physics: what does a circuit really compute, what does it forget, what must be known exactly?
3. from the answer back: which numbers does the user look at, and what is the least work that proves them?
4. from information: what is the shortest description of a waveform, and can one compute in that form?
5. from a rule broken: take each assumption everyone makes (one time for all nodes, voltages as unknowns, Newton, a matrix, forward in time) and design the simulator that drops it.
Each hands in at least ten ideas and one complete architecture, with a runnable toy on real transistor equations that checks itself against ngspice.

**Stage 2, meeting the record.** Each design is compared with `docs/research` and the literature: new, known, or known to fail and why. Known does not mean dropped; rediscovery is evidence.

**Stage 3, crossing.** Two agents breed the best parts into at most three designs.

**Stage 4, trial.** Each design and round 6's winner run the same cases on real BSIM4, quiet and busy, small and large, with a stated kill line. A critic who invented none of them tries to break each: hidden sequential work, accuracy, convergence, memory, circuits it cannot run.

**Judged by** measured or counted cost on our cases, never by elegance. Every idea, dead ones included, gets a ledger row and a verdict in depth.

**Changed 2026-12-22 (owner):** round 7 runs after the campaign has settled the ledger, and is followed by the final trial and the paper (`docs/paper/OUTLINE.md`). Its ideas get ledger rows and are tested the same way.
