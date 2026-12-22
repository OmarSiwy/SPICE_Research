# Research: start here

Everything the project has researched, in one place: what the best simulator should do, what was tried, why each idea was taken or discarded, and what nobody has tested. Built on 2026-12-22 from 125 documents (about 470,000 words): the owner's teaching collection, ESpice's performance notes, research rounds 1 to 5, the measurements on real cores and cards, and the builders' decisions.

**How to use it.** Find your question below and read that topic's "The answer". Before proposing an idea, run `python3 find.py <words>`, then `python3 find.py -v <id>` for its reasoning. If it was discarded, answer the recorded reason first. If its assumptions are out of date, say which.

## By question

| Question | Read |
|---|---|
| What does a run cost, and what stays sequential? | [01 cost model](01-cost-model.md) |
| Which equations: NA, MNA, charge/flux, tableau, MONA, state space? | [02 formulations](02-formulations.md) |
| How to reach the operating point; Newton, limiting, sweeps | [03 operating point and Newton](03-operating-point-and-newton.md) |
| Steps, events, skipping, windows of steps, parallel in time | [04 transient and time](04-transient-and-time.md) |
| AC, noise, sensitivity, pole-zero, periodic, envelope, Monte Carlo, digital | [05 other analyses](05-other-analyses.md) |
| Ordering, factor, solve, lanes, many right-hand sides | [06 linear solver](06-linear-solver.md) |
| Extracted layouts, supply meshes, torn Krylov, wire reduction | [07 large and post-layout](07-large-and-post-layout.md) |
| When a card wins; launches, layouts, what is missing | [08 GPU](08-gpu.md) |
| Zig, Gompute, lanes, f32, bitwise rules | [09 toolchain and precision](09-toolchain-and-precision.md) |
| BSIM4 and PSP cost, model compilation, math functions | [10 device evaluation](10-device-evaluation.md) |
| Layout, cache, prefetching, threads, allocators, the five properties | [11 CPU architecture](11-cpu-architecture.md) |
| Planner, machine file, scheduler, bench, oracles | [12 planner, scheduler and tests](12-planner-scheduler-and-tests.md) |
| How fast are we against ngspice, and what is each number worth? | [13 against ngspice](13-against-ngspice.md) |
| Papers and patents, and our rule for each | [14 references and patents](14-references-and-patents.md) |

## By factor of the cost

`time = set-up + steps x (passes + iterations x (evaluations x ns / workers + assembly + factor + solve + barriers))`

| To reduce | Search | Topics |
|---|---|---|
| the length of the chain (steps x iterations) | `find.py -f steps`, `-f iterations` | 03, 04 |
| evaluations | `find.py -f evaluations` | 04, 10 |
| time per evaluation | `find.py -f "ns per evaluation"` | 10 |
| assembly, factor, solve | `find.py -f assembly`, `-f factor`, `-f solve` | 02, 06, 07 |
| set-up, memory | `find.py -f set-up`, `-f memory` | 11, 12 |

**The bottleneck depends on the circuit.** Small and pre-layout: evaluation today, then the serial chain. Extracted layouts: the matrix, 10 to 100 times the evaluation once kernels land (counted, not timed; topic 07).

## What was never settled

`find.py -s "never tested"` and `-s "closed: argued"`. Verdicts headed `OPEN: re-judge` were discarded or shelved under costs or a question that has changed (evaluation 900 to 76 ns; waking threads 11-29 to 0.9 us; arithmetic then, independence now): `grep -h "^### .*re-judge" verdicts/*.md`.

## Files

| Path | Holds |
|---|---|
| `NN-*.md` | one topic each: the answer, what to do, measurements, closed, open, code, references |
| `ideas.tsv`, `find.py` | every idea on one row; the search |
| `verdicts/` | each idea TAKEN, DISCARDED or OPEN, with reasoning, assumptions, lesson, and what would reopen it |
| [LESSONS.md](LESSONS.md), `lessons-*.md` | our mistakes and the rule each one gave |
| `examples/` | small programs that show a technique and check themselves |
| `coverage.tsv` | where every section of every source went |
| `sources/`, `sources/MAP.tsv` | the original reports, unedited, and where they came from |

Standing documents: `../DECISIONS.md` (choices in the code), `../ARCHITECTURE.md`, `../BENCH.md`, `../DEVICE_INTERFACE.md`; measurements with their scripts in `../../research/`.

## Adding to it

1. Put the report, unedited, in `sources/<round>/<topic>/`.
2. Add or change its rows in `ideas.tsv` (tab-separated, sorted by id; ids are never reused).
3. Write or amend the verdict in `verdicts/`. Amend with a dated line; never delete the old reasoning.
4. Update the topic's answer, and `LESSONS.md` if something went wrong.
