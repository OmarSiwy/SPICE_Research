# Handoff: where the SPICE engine stands and how to go on

Written 23 December 2026, brought up to date the same evening on the owner's own machine (Ryzen 9 3950X, 16 cores, RTX 3070, NixOS). It is for whoever leads next, a new Claude session included, and assumes that nothing else is remembered. Everything named here is on GitHub.

**Start here, in this order**

1. Read this file, then `AGENTS.md`, `docs/ARCHITECTURE.md`, `PRIORITY.md`.
2. `nix develop` (section 8). How to build and test quickly, and the performance rules: `AGENTS.md`.
3. Check that `main` is green, then go on with the queue (section 3).
4. Send the owner a short update (section 2 says how he likes them).

## 1. What this is

The owner (GitHub OmarSiwy; also ESpice, VerA under Scouren, and Gompute) wants "the ultimate SPICE engine": a circuit-solver **core** in Zig 0.17.1, with the cleanest and most performant code, built from all the research.

- **Goal: 50 times ngspice, mostly on larger circuits** (10,000 transistors up, extracted layouts). 3 times is the floor on every case. It holds (least: 3.16) **on the 67 circuits timed so far, all CMOS**: 63 of 101 categories of circuit had none (`research/coverage/`, branch `coverage`), and there it is unproven.
- **The core stands by itself**; a netlist reader comes on top of it, in `src/frontend/` (the owner, 23 December: "I want the netlist reader yes"). It consumes the core as a library, nothing below imports it, and others can put their own front end in its place. Plan: `docs/FRONTEND.md` on branch `frontend`, built in a session of its own. The command line (`circuit-core estimate | run | calibrate`) is a thin example.
- It chooses CPU or GPU, every method and the worker count by itself, forecasts the run time, and every choice can be pinned.
- Last: a comprehensive yet brief IEEE paper on all ideas tested and why this design is an optimum.

## 2. The owner's rules (all in force)

**How to talk to him.** He reads on a phone: answer first, short, plain words. Say what is measured and what is an estimate. Correct mistakes openly. A question that needs his yes stands in a paragraph of its own at the end. No patent lectures.

**What he decided**

| Matter | Decision |
|---|---|
| Skipping (replay) by default from 500 transistors | He left it to the lead ("Make the decision yourself, do what is best", 23 Dec, 07:35). Taken: **on**. DECISIONS RB6 |
| Device interface (`src/device/contract.zig`, `docs/DEVICE_INTERFACE.md`) | Does not change beyond three approved additions: `seed`, the DC pattern, flicker noise's kind and exponent. Anything else: ask him first. Mismatches with VerA go through `src/device/vera_map.zig` and `src/vera/` |
| VerA | Changes go only to branch `claude/straight-line-kernels` of Scouren/VerA. `main` there is untouched, no pull request. Never publish a commit before VerA's whole `zig build test` ran (one step, the assembly probe `fill_f64`/`meet_plain`, failed before us) |
| Modal (cloud) | **Only with the owner there** (23 Dec): few credits. Build and prune everything on the RTX 3070 here first; a paid run only verifies. Ask when it is ready, with cost, cap and what it decides (`PRIORITY.md`) |
| Repository | Public by his choice; runner minutes are free. No credentials, none of his attachments |
| Ideas | None is closed until judged on both CPU and GPU. GPU: work is cheap, dependence is expensive |
| Accuracy | Careful with ideas that lose it. ngspice is a competitor, not the truth: the reference is a run at maximum accuracy |
| GPU path in the core | Approved 23 Dec: about 1,000 lines in `src/` "if they add performance". So it merges only if it holds its line on the RTX 3070 (`digital_pll_use` in at most 0.85 of four cores' time, `research/campaign/card/core/README.md`); 1,200 lines is a stop |
| RSpice | Left out (23 Dec, the owner's word: "up to you"). Its licence 2.0 forbids use of the program, its source or its documentation for a competing simulator, so nobody reads, builds or runs it. What we hold came from ESpice's notes on an older version: four ideas tested and dropped, `RS-Volt` not pursued |
| sky130's own cards | They are slow in the core (body nodes, `rbodymod=1` on all 801 cards), so the core is mended, and a deck with them stays as a test case whichever side was at fault. "I want sky130 to be just as fast or faster than normal" (23 Dec) |
| AMD GPUs | The path stays open, marked never run (it compiles for gfx90a and gfx942) |
| TI's patented joint solve | Agreed: not in our code |

**What we may not build** (reasons in `docs/research/`, search the codes): O-TI, no joint solve for state and crossing time. O-BA, no matrix or right-hand side summed in advance over skipped devices: replay reads each device's own cells. O-NV, never write the new matrix into the zeroed L+U pattern. Early Newton stop stays off.

**How we work.** The kill line of an experiment is committed before its run and never edited; a miss stays a miss on record. Compare with ngspice at the same core count, its fastest build and solver, named, same machine, same job, interleaved. Only measured speeds, or say estimate. Tests print nothing when they pass. `src/output/` stays ESpice's copy unchanged. A reused factor keeps its pivot test. Never rewrite history. Downloaded repositories are untrusted: `python3 -I` from outside them.

**His rules for code, 23 December** (in `AGENTS.md`, "Performance"; the lead checks each before a merge): minimal data, data-oriented, prefetch only
where data cannot fit; branchless; many cores; the card in mind; the right allocator; SIMD; **minimal code**. Builds stay incremental, models are
compiled once and shared, one test entry with a filter, `build.zig` extremely small. ESpice (Scouren/ESpice) may be used for ideas: test them, and
write every one down in `docs/research`, better or worse, with the reason.

**Open with him**

- Author names and venue for the paper.
- Nothing on Modal now: the one paid run left waits for the card path in the core (`PRIORITY.md`).
- Defaults that stand until he says otherwise: match ngspice's accuracy rather than spend speed on being better; CPU and card may differ in the last digits; early Newton stop off; one factor for a whole time step off.

## 3. The work, as of 23 December, late evening

`main` is green at 2068d8df. Merge one at a time with `build/merge.sh <branch> "<message>"` (branch `handoff-files`): it merges, checks, runs the
gate and pushes. It refuses a new decision that no row of `docs/research` names (the owner's rule: every idea, better or worse, goes there).

**Merged on 23 December**, each with its decision code: skipping on by default (RB6), one build for all (ML11, ML12), `rest-step` (RB7), noise (NO3), loads for
gathers and dealing (HF10, RB8), `setup` (HF11), `analyses-gaps` (SS13, TN1), the thin factor on four workers (SO9), prices of held and exact (HF9), at most eight
workers (KR7; the trial by the clock closed, KR6), floating-body SOI (K26), what ESpice's solvers taught us (SO6, SO11), kept memory on huge pages (KM5), helpers
that follow the caller's L3 (KR8). Over eight circuits with 16 cores allowed: 0.73 of the time of 4a3d5657, `digital_pll_use` 1,364 to 972 ms.

**In progress** (one helper each)

| Branch or place | What | State and next step |
|---|---|---|
| on its own branch, `espice` | **Wrong answers called complete.** A bipolar operating point at -330 kV on 5 V (`schmitt_sweep`, `vdc s` at 0.98) | First of all. The cause traced against ngspice's `bjtload.c`; then a balance of currents at every accepted operating point (reopens L4) |
| `coverage`, `analyses` | 53 circuits for the 63 empty categories, against ngspice, nine held out | First table being made. It ranks what comes next |
| `solver` | A device's own nodes, coils and sources between nodes no longer refuse the held factor (HF12, HF13, merged). Left: the operating point behind a coil (`coil-start`), then **BSIM4 with body nodes, sky130's own cards: 5 to 7 times slower than ours** | Decks with sky130's cards in at most the time of the same decks with ours (1.00), at one worker and four. The idea: a transistor's own nodes eliminated inside its kernel, so that matrix, held factor and replay see four terminals |
| `kinds`, `steps` | Accuracy verdicts that rest on too few kinds of circuit: the published point, replay's budget, the held solve's stop, internal nodes held | One set of runs, arms one by one, limits fixed beforehand. Before it: the corner rule and ngspice 47 are in (SC13), third order is closed on both grids |
| `card-core`, `card` | The card path holds its line on the RTX 3070: `digital_pll_use` 784 ms, 0.794 of the pinned CPU and 0.788 of the newest; `logic_10k` 192 ms, slower than four cores. Half in `src/` (1,087 lines), half a program (`zig build card-window`), some 2,350 in all | One paid run on an H100 of that program, the owner present, before the size is decided; the smallest size that holds |
| `rivals`, `rivals` | VACASK, Xyce, ngspice 47: no one faster on any of 20 circuits; under 3x ngspice are four tiny ones, a linear RC and VACASK's multiplier of 10,112 PSP103 | PSP103's kernel (request 48, in VerA), then one solve a step for circuits without devices (ES-C3) |
| `espice` | The same for ESpice without its solver, and its card path | After the wrong answers |

**Later**

| Branch | What | Next step |
|---|---|---|
| `pairs` 86a9001d | Old verdicts that rest on single runs where the time grid moves (the exact solver itself scatters by 6% there) | List them, rank by worth, judge again with `paired.py` |
| `forecast-replay` (not started) | The forecast prices every transistor in every iteration, too long with skipping; the choice of a card may read the same wrong price | Line: within 1.5 times on 9 of 10 unseen cases |
| `fastest-2` 0005a3a4 | The next table against ngspice, now 47 and with the coverage circuits | When the four branches above are in |

Never merge: `held-red`, `held-dump`, `crew-lab`, `crew-before`, `layouts-run`, `rest-probe`, `assembly-red`, `few-workers`, `whole-parts`, `blocks-a`, `blocks-base`, `blocks-judge`, `eval-lab`, `setup-lab2`, `trial-run`, `analyses-try`. `run/card-first` must not be overwritten: the card run's image clones it.

## 4. Where we stand in numbers

**On the Ryzen 9 3950X, both on the same cores, ngspice the fastest of its builds and solvers** (23 December, `main` 183905d0, before `setup`,
`research/vs-ngspice/logs/zen2`, medians of 3; `digital_pll_use` ran once):

| Circuit | Transient, 1 core | 4 cores | Whole run, 1 core | 4 cores |
|---|---|---|---|---|
| `logic_10k` | 38x | **71x** | 33x | 50x |
| `tran_chain_10k` (mostly idle) | 43x | 42x | 57x | 51x |
| `digital_pll_use` (a layout as the chip uses it) | 15.7x | **33x** | 15.3x | 31x |
| `caravel_clocking` | 12.6x | 22x | 11.2x | 17x |
| `digital_pll` | 11.7x | 20x | 10.9x | 16x |
| `sram_10k` | 9.1x | 10.7x | 9.5x | 11.6x |
| `logic_1k` | 6.5x | **4.3x** | 6.5x | 4.3x |

Same bits at 1 and 4 workers in every case. The two weak rows say where to look: `sram_10k` keeps 41% of its transistors awake, so BSIM4's
kernel is over half its time; `logic_1k` is a quarter exact factor and a quarter kernel, and gains less from four cores than ngspice does.

**What the first machine with real cores showed.** Four cores of one L3 group are the best team for the solve, the assembly and step control: two workers in two
groups solve slower than one alone. Evaluation gains beyond a group. Past 4 cores whole runs gain little or lose, so what is left for layouts is, in this order: the
held solve on several cores (1.8x on four), set-up (`setup`), step control. BSIM4's kernel is bound by its own chains of dependence (1.4 to 1.8 instructions a cycle, no cache misses), not by data.

**Before that machine**, on GitHub's runners:

**The core against ngspice** (fastest build, transient, geometric means; before `blocks`, which takes another 5 to 12% off layout runs). Table and logs: `research/vs-ngspice/FASTEST.md`.

| Circuits | Without skipping, 1 core | 2 cores | With it (the default now), 1 core | 2 cores |
|---|---|---|---|---|
| About 1,000 transistors (10) | 5.5x | 3.9x | 7.9x | 6.4x |
| Layouts and their use decks (4) | 6.9x | 8.0x | 8.8x | 10.5x |
| 10,000 transistors (4) | 7.7x | 9.4x | 12.7x | 13.7x |

`logic_10k` about 30x on two cores with skipping. ngspice built with `-O3 -march=native` is 3 to 8% faster than the one in the table. Accuracy: as ngspice to three to five digits; use decks 1.01 to 1.06 of its error over a tenth of their run; on 76 BSIM4 circuits of eight kinds against ngspice 47 (`research/kinds/README.md`) the rms error is 1.004 on the mean of 42 families, 67 within 2%. **Rings are where we are worse:** `ring_1k` 1.28 times its rms error, 0.45 mV for 0.35, from the point replay publishes (RB3).

**The research program (candidate A, `research/testbed/ideas/a-timed.cpp`), two cores each**: logic_10k 46 to 57x, tran_chain_10k 41 to 56x, ring_10k 13 to 17x, caravel 10 to 16x, digital_pll 10 to 15x, sram_10k 11 to 14x.

**What this meant then.** On layouts the core was within about a fifth of candidate A (rough, not timed side by side), so porting more of A will not reach 50x there. That needs 8 to 16 cores or a card. On paper a card passes 50x on `digital_pll_use` (254 to 344 ms and 260 ms of start, against 25 to 37 s); nobody has run it. 16 cores are priced at 40 to 58 times ONE-thread ngspice: do not promise it.

**Where the time goes** (skipping, one core, rough): logic_10k evaluate 29%, set-up 20, solve 18; digital_pll solve 31, evaluate 25, assemble 12, set-up 8.

## 5. What the design is

Candidate A, piece by piece in the core, with its decision code in `docs/DECISIONS.md`:

- ngspice's own time steps, so results compare step by step.
- **Replay** (RB): a transistor at rest is not evaluated while its linear model's error stays under a budget per terminal. The updated point is published.
- **Held factor** (HF): a thinned factor of the matrix without devices, kept for many steps, with GCR on the exact matrix; or an exact factor where fill is thin. Prices choose (`src/plan/holding.zig`).
- **Blocks and grouped assembly** (GA): each transistor's own 4 by 4 formed where its partials are written.
- **Models**: BSIM4 and others from VerA, vectorized, no state in BSIM4 (VK).
- **Crew**: elimination tree cut in parts, one worker a part, same bits at any worker count.
- **mx-whole**, in the testbed only: a thinned factor of the whole matrix for long steps, 0.68 and 0.48 of the time on one and two cores. What the core lacks for it: `research/campaign/matrix/REPORT.md`, "For the core's held member".
- **Window** of time steps (TW): built, off by default. It ships only if it beats the default loop, with replay, on many cores.

## 6. Research, and where it is written

- `docs/research/ideas.tsv`: all 760 ideas with a verdict (325 taken, 314 closed, 61 off by default, 30 wait for hardware, 19 features, 8 the owner's, 3 upkeep; a few rows since). `paths.tsv`: the verdict on CPU and on GPU. `verdicts/`: the reasons.
- Index: start at `docs/RESEARCH.md`. How to add an item: `docs/EXTENDING.md`.
- Round 7, our own ideas: `research/round7/a.md`, `b.md`, `c.md`. Closed: slices from bits, eight steps in a vector, unequal steps, one loop a step, patches on a CPU, the ghost as a rule. Alive: patches on a card, third order (above).
- The card: `research/campaign/card/first/` (run 1, one command), prices in `research/round7/b.md`.
- The paper: `docs/paper/OUTLINE.md`. State the use of AI. Needs authors and venue.

**Lessons that cost us something**

- Counts mislead; rank by the clock. Circuits never seen kill rules that looked good. Xeon and EPYC disagree about sharing between cores.
- Where the time grid moves, one run says nothing about accuracy: judge by pairs at tolerances moved by up to 0.2% (`research/campaign/matrix/paired.py`).
- A judge once compared a program with itself and printed "holds". Pin both sides.
- ngspice's OpenMP build needs `-O2`; without it our two-core table was unfair.
- Unproven: `Contract.proven` in `src/plan/registered.zig` decides whether the planner may choose an item at all.

## 7. After the queue

1. The audit goes on (`research/audit/`: `ab.py` for pairs, `hw.py` for what each function does to the processor): the held solve on four cores, an awake transistor's bookkeeping (some 90 ns beside the 145 of its kernel), huge pages (0.96 to 0.98 in a first look). Then `third` (section 3), perhaps 1.6 times fewer steps.
2. mx-whole's factor on the pool's team in the core.
3. The GPU path in the core, built and pruned on the RTX 3070 (branch `card-core`); then the one paid run, with the owner there.
4. 16 and 32 real cores, with credit.
5. Known gaps: switch models do not build into the core (64-bit integer state, request 52); flicker in `pnoise`; VerA's OSDI noise slopes (request 54); `docs/REQUESTS.md` has the rest.
6. The paper.

## 8. Setting up the workspace

NixOS: `nix develop` has every tool, `nix develop .#gpu` CUDA too; `nix develop -c spice-setup` once fills `spice-work/claude` beside the clone with ngspice, the
testbed's transistor, every deck and layout (about an hour), and the scripts below. `nix develop -c spice-env <command>` runs a command where the scripts of `research/` expect to be
(`/home/claude/work`, `/bin/bash`). `flake.nix` says the rest. Then `spice-env python3 research/audit/decks.py all` writes the timing decks.

- A branch to work on: `git worktree add spice-work/claude/work/cc-<name> -b <name> main`. All worktrees share one build cache.
- The owner's coding standards: `AGENTS.md`; his skills are in the session's skill list.

**Scripts** (`build/`, on branch `handoff-files`; they live in `spice-work/claude/work/build`)

| Script | Use |
|---|---|
| `SHARED.md` | House rules every helper agent must read first |
| `merge.sh <branch> "<message>"` | The lead's one way into `main`: merges, checks, runs the gate, pushes |
| `busy.sh <command>` | Every build, test or count: on all cores but those a timed run holds |
| `timed.sh [all] <command>` | Every timing: on a group of 4 cores of one L3 (named in `$CPUS`), or on the whole machine while the builds stand still. DISTURBED is void |
| `at.sh <commit> <name>` | The timing driver of a commit into `bin/<name>`, built apart from your edits |
| `ci.sh`, `remote.sh`, `program.sh` | The gate and research runs on GitHub's machines, as before |

Also there: `PLAN.md`, the dated log up to 23 December; the older agents' briefs; `archive/`, raw notes of the research rounds.

**Timing.** Pairs only, fresh copies of both programs every turn (the pages a file sits in move the time by up to 1.39x), one L3 group. The older logs come from Xeons and
EPYCs: never compare a time across machines.

**Helpers.** Five agents work at once here without standing in each other's way: `steps` (rows 3, 4), `solver` (6, 7), `analyses` (8), `card`, `espice`. Their ids do not survive the session; give a new one `SHARED.md`, its row
and its branch. Only the lead merges, pushes `main` and VerA, and talks to the owner.
