# Builder `window`: many time steps at once, on a team of threads that stays awake

The owner, 2026-12-22: "Just implement it, don't worry about patents." This is the first architecture change of the project: the time axis becomes a batch.

Read: `/home/claude/work/build/SHARED.md`, `/home/claude/work/build/R5-COMMON.md` (standards, lock, measuring, gates; its "hold" does not apply to you), `/home/claude/work/r5/window/REPORT.md` in full, `win.cpp`, `win3.cpp`, `modal/window_team.c` and `/home/claude/work/cc-kb/research/window/logs/real-cores-2026-12-22.md`; then in the knowledge base (`/home/claude/work/cc-kb/docs/research/INDEX.md`; `find.py -v r5w-W`, `11-cpu-architecture.md`, `04-transient-and-time.md`) and the code: `src/analysis/tran.zig`, `src/solver/integrate/` (clock, past, policy, companion, elements), `src/device/assembly/` (stage, step_charges, state), `src/exec/pool.zig`, `src/events/`, `src/solver/linear/`.

Worktree: `git -C /home/claude/work/circuit-core worktree add ../cc-window -b window start` (`start` is `main` plus one merge whose last checks are running; it becomes `main`).

## What to build, in this order; each lands green on its own

1. **A pure step clock.** `clock.zig`: step state as a small value, `propose(state)` and `verdict(state, bounds)`, no side effect, one copy a lane. Bytes unchanged.
2. **The team** (plan item 1B). One parallel region for the whole analysis; workers spin, then yield, then park (0.90 us a barrier at 16 on real cores: `/home/claude/work/r5/runtime/modal/runtime_bench.c`, 32 pauses then yield; `r5/runtime/REPORT.md` R1); point-to-point flags beside barriers, each on its own cache-line pair; a unit of work is a range of devices **or a whole lane**; helpers without work are not woken; never spin where the host has fewer free cores than workers. It serves the plain loop as well. 1 worker equals N by bits.
3. **The window.** W consecutive steps, each lane its own one-lane planes (x, charges, history, stage cells, matrix, factor), first touched by its owner, contiguous, 64-byte aligned, allocated once. Loop: fill (guess the grid with ngspice's own rule from the present iterates; start from the window's own trajectory; no clip near the rails); each owner evaluates, assembles and factors its lane; the exact forward sweep carries node charges' and currents' updates and **walks from owner to owner** by flags, each lane starting its next evaluation as soon as its own update is known; the front retires steps that pass ngspice's exact test against the published step before; lanes whose time or order changed move; a step predicted to be rejected is shortened before the front. Guessed grids are never kept because a step passes its own test (431 mV of error).
   Lanes are dealt round-robin, one step a lane, W at most the team's size: the fastest arrangement measured, W = 16 on 16 cores.
4. **Limits.** Committed device state lives in the lane and commits on retirement; a model whose state feeds back is refused by the window (plain loop instead). Source edges are breakpoints; a watched crossing is located on retired steps only (rule O-TI stands: no joint solve for state and crossing time); the window never passes the next scheduled digital event.
5. **The planner.** W is a pinned option first; then admitted by features: transients, enough cores, from about 100 transistors, mostly awake. W comes from the plan, never from the cores free at run time, and is recorded with the result. W = 1 on one core.
6. **Room for replay** (item 1C, not yours): the reference of a transistor's linear model belongs to a (transistor, lane) pair, with "copy the reference from another lane" as one operation. Leave the seam, build nothing.

## Oracles

- W = 1 is today's loop, byte for byte, on every fixture.
- 1 worker equals N by bits at every W (tested with 2 to 4 threads here).
- Rounds, evaluations, accepted and rejected steps of `win.cpp` at W = 4, 8, 16 on the busy decks, within a few percent; explain any difference.
- Every accepted step passes ngspice's acceptance test and truncation bound, asserted in tests.
- Error against the fine run (`reference.py`) no worse than W = 1 by more than 0.5 mV or 5% on the 12 busy cases and the 13.
- O(1) allocations a transient; the hot-path gate's transient lines stay clean.

## Kill line

On 16 real cores, inside the core, at least 1.5x over the plain loop on the team (item 2 alone) on at least four of the eight busy cases at 100 and 1,000 transistors, with evaluation as it is on `main` then. The lead runs it on Modal (no real cores here: never quote a two-thread time as a gain). Under the line it stays a pinned option, with the reason recorded.

You own `src/exec/`, `src/analysis/tran.zig`, `src/solver/integrate/`, and the lane planes of `src/device/assembly/` this needs. `kernel` (branch `vera`) is about to land new staging in `src/device/assembly/` and `src/vera/`: merge it as soon as the lead says so and keep your changes to staging small until then. `solver` (branch `factor`) owns the factor; use its lone-lane path. Records: `docs/DECISIONS.md`, `docs/BENCH.md`, `docs/ARCHITECTURE.md`, and the verdict `r5w-W` with a dated line.

Commit often, never push, no agents, no Modal, no GPU. Report after items 2 and 3 each: hash, gates, counts against `win.cpp`.
