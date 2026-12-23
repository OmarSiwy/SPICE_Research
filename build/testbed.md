# Builder `testbed`: one program in which every idea is a switch

Read: `/home/claude/work/circuit-core/docs/research/CAMPAIGN.md`, `INDEX.md`, `01-cost-model.md`, `04-transient-and-time.md`, `LESSONS.md`; `/home/claude/work/r5/SHARED.md` (rules, lock); `/home/claude/work/r5/window/REPORT.md` with `win.cpp`, `win3.cpp`, `gen.py`, `gen2.py`, `acc.py`; `/home/claude/work/r5/small/` (its transient engine), `/home/claude/work/r5/solver/` (its matrix benches), `/home/claude/work/r5/timeloop/exp/`; `research/vs-ngspice/compare.py` and `reference.py`. Build on them; do not start over.

Work in `git -C /home/claude/work/circuit-core worktree add ../cc-testbed -b testbed main`, folder `research/testbed/`. Research code: C++ or C and Python, clean and commented, not the core. It must be readable by the agents who will add ideas to it.

## What it is

1. **Transient bench** on real BSIM4 (VerA's model or the straight-line kernel behind one function), from `win.cpp`. With every switch off it is ngspice: the same accepted, rejected and iteration counts on every case. It reports counts by term of the cost equation (steps, dependent rounds, iterations, evaluations, assembly entries, factor pairs, solve entries, bytes moved) and the error against the fine run. Times only under the lock, single core; the modelled time on 1, 4, 16 and 64 cores and on a card comes from one cost file with today's measured prices.
2. **Operating-point and sweep bench**, same rules.
3. **Matrix bench**: real matrices with values over a run: the busy cases, the shuffled ones, and extracted layouts from round 4 (`/home/claude/work/r4/bigdesigns/`, untrusted data: `python3 -I`, scripts outside that directory). KLU as the reference.
4. **Cases**: `quiet` (2), `busy` (4), `truncation-limited` (2), `linear-heavy` (2), `layout` (3 matrices), `large` (1), each with a fast size so that a full pass over all switches of a batch takes minutes, not hours. Fine references stored once.
5. **An idea is one file** in `ideas/` with a small header: ledger id, what it changes, class, kill line written before the run, and the hooks it fills (predictor, step rule, acceptance, start of a step, evaluate, assemble, factor, solve, order of steps, windowing). The main loop stays one readable loop with those hooks. `python3 run.py <ids...>` runs them on the cases, writes one JSON a run (commit, date, machine, seeds) and one table: counts and error against baseline and, at equal error, the saving on each case. `run.py --together a b c` combines; `--leave-out` does the ablation.
6. **Equal error**: for any idea that changes the answer, the runner sweeps its tolerance and compares work at the error the baseline reaches.
7. **Bounds**: `bound.py <term> <case>`: the most any idea on that term could save, from the logged counts.

## Prove it with six known results

Reproduce, through the runner, results already in `docs/research`: the window at W = 8 (r5w-W), first-order replay's counts, TR-BDF2 at equal error, the torn start, quadratic prediction, and values-only on the held factor. Where a number differs from the record, find out which one is wrong.

Then write `research/testbed/README.md` (one page: how to add an idea, how to read the table) and commit. No agents, no Modal, no GPU, never push; `flock /home/claude/work/build/heavy.lock` for timed runs and long compiles. Reply in at most 300 words: what reproduces, what does not, how long a batch takes, and what an idea cannot yet express.
