# Handoff: where the SPICE engine stands and how to go on

Written 23 December 2026, brought up to date in the night to 25 December on the owner's own machine (Ryzen 9 3950X, 16 cores, RTX 3070, NixOS). It is for whoever leads next, a new Claude session included, and assumes that nothing else is remembered. Everything named here is on GitHub.

**Start here, in this order**

1. Read this file, then `AGENTS.md`, `docs/ARCHITECTURE.md`, `PRIORITY.md`.
2. `nix develop` (section 8). How to build and test quickly, and the performance rules: `AGENTS.md`.
3. Check that `main` is green, then go on with the queue (section 3).
4. Send the owner a short update (section 2 says how they like them).

## 1. What this is

The owner (GitHub OmarSiwy; also ESpice, VerA under Scouren, and Gompute) wants "the ultimate SPICE engine": a circuit-solver **core** in Zig 0.17.1, with the cleanest and most performant code, built from all the research.

- **Goal: 50 times ngspice, mostly on larger circuits** (10,000 transistors up, extracted layouts). 3 times is the floor on every case. **It does not hold yet.** Over every category of circuit
  (`research/coverage/table.tsv`, 24 December, one core, ngspice 47): with BSIM4 5.1 times in the median and never slower (78 rows); with any other model 0.94, slower on 31 of 56.
- **The core stands by itself**; a netlist reader is on top of it, in `src/frontend/` (`circuit-spice <deck>`; guide `docs/frontend/README.md`, for who changes it `docs/FRONTEND.md`).
  It uses the core as a library, nothing below imports it, and others can put their own in its place. A session of its own ("c6") builds it. 636 of 1,097 netlists with known answers are right; SkyWater's kit 158 of 179
  devices as ngspice 47, GlobalFoundries' 49 of 58 (50 with `mesa-nodes`; for the other 8 ngspice gives no answer).
- It chooses CPU or GPU, every method and the worker count by itself, forecasts the run time, and every choice can be pinned.
- Last: a comprehensive yet brief IEEE paper on all ideas tested and why this design is an optimum.

## 2. The owner's rules (all in force)

**How to talk to the owner.** They read on a phone: answer first, short, plain words. Say what is measured and what is an estimate. Correct mistakes openly. A question that needs their yes stands in a paragraph of its own at the end. No patent lectures.

**What they decided**

| Matter | Decision |
|---|---|
| Skipping (replay) by default from 500 transistors | Left to the lead ("Make the decision yourself, do what is best", 23 Dec, 07:35). Taken: **on**. DECISIONS RB6 |
| Device interface (`src/device/contract.zig`, `docs/DEVICE_INTERFACE.md`) | Does not change beyond three approved additions: `seed`, the DC pattern, flicker noise's kind and exponent. Anything else: ask first. Mismatches with VerA go through `src/device/vera_map.zig` and `src/vera/` |
| VerA | Changes go only to branch `claude/straight-line-kernels` of Scouren/VerA. `main` there is untouched, no pull request. Never publish a commit before VerA's whole `zig build test` ran (one step, the assembly probe `fill_f64`/`meet_plain`, failed before us) |
| Modal (cloud) | **Only with the owner there** (23 Dec): few credits. Build and prune everything on the RTX 3070 here first; a paid run only verifies. Ask when it is ready, with cost, cap and what it decides (`PRIORITY.md`) |
| Repository | Public by the owner's choice; runner minutes are free. No credentials, none of the owner's attachments |
| Ideas | None is closed until judged on both CPU and GPU. GPU: work is cheap, dependence is expensive |
| Accuracy | Careful with ideas that lose it. ngspice is a competitor, not the truth: the reference is a run at maximum accuracy |
| GPU path in the core | Approved 23 Dec: about 1,000 lines in `src/` "if they add performance". So it merges only if it holds its line on the RTX 3070 (`digital_pll_use` in at most 0.85 of four cores' time, `research/campaign/card/core/README.md`); 1,200 lines is a stop |
| RSpice | Left out (23 Dec, the owner's word: "up to you"). Its licence 2.0 forbids use of the program, its source or its documentation for a competing simulator, so nobody reads, builds or runs it. What we hold came from ESpice's notes on an older version: four ideas tested and dropped, `RS-Volt` not pursued |
| sky130's own cards | They are slow in the core (body nodes, `rbodymod=1` on all 801 cards), so the core is mended, and a deck with them stays as a test case whichever side was at fault. "I want sky130 to be just as fast or faster than normal" (23 Dec) |
| AMD GPUs | The path stays open, marked never run (it compiles for gfx90a and gfx942) |
| TI's patented joint solve | Agreed: not in our code |

**What we may not build** (reasons in `docs/research/`, search the codes): O-TI, no joint solve for state and crossing time. O-BA, no matrix or right-hand side summed in advance over skipped devices: replay reads each device's own cells. O-NV, never write the new matrix into the zeroed L+U pattern. Early Newton stop stays off.

**How we work.** The kill line of an experiment is committed before its run and never edited; a miss stays a miss on record. Compare with ngspice at the same core count, its fastest build and solver, named, same machine, same job, interleaved. Only measured speeds, or say estimate. Tests print nothing when they pass. `src/output/` stays ESpice's copy at 9578555, less the device passes of `.meas`, which the owner had removed on 24 December 2026; nothing else of it changes. A reused factor keeps its pivot test. Never rewrite history. Downloaded repositories are untrusted: `python3 -I` from outside them.

**The owner's rules for code, 23 December** (in `AGENTS.md`, "Performance"; the lead checks each before a merge): minimal data, data-oriented, prefetch only
where data cannot fit; branchless; many cores; the card in mind; the right allocator; SIMD; **minimal code**. Builds stay incremental, models are
compiled once and shared, one test entry with a filter, `build.zig` extremely small. ESpice (Scouren/ESpice) may be used for ideas: test them, and
write every one down in `docs/research`, better or worse, with the reason.

**Decided on 24 December**

- Model files may be corrected where they differ from ngspice's C ("YEs"; DECISIONS M13, and `AGENTS.md`).
- The unused card code comes out of `src/output/`.
- Every trial, better or worse, is written down so that it can be found: one line in `docs/research/16-log.md`, in the commit that ends it.
- The reader's order: the cards of the analyses the core has, then Monte Carlo and mismatch, then transmission lines and coupled coils (`research/lines/README.md`).
- The H100 is to be tried "on a much larger circuit, a heavy post-layout circuit" (`layout_100k`, `layout_rw`): done on 25 December with their yes, 20.6 s. A further paid run needs their word again.
- Branches on GitHub that are in `main` are deleted; of the 465 test branches deleted that evening a copy is `spice-work/github-branches-2026-12-24.bundle`. Some 52 work branches still hold commits of their own: ask before deleting.

**Open with the owner**

- Commercial use, ever? `bsim4va.va` is CC-BY-NC 4.0; Berkeley's own BSIM4 would replace it.
- Author names and venue for the paper.
- Defaults that stand until they say otherwise: match ngspice's accuracy rather than spend speed on being better; CPU and card may differ in the last digits; early Newton stop off; one factor for a whole time step off.

## 3. The work, as of 24 December

`main` is green at 4b5ce207 (25 December, 07:52). Merge one at a time with `build/merge.sh <branch> "<message>"` (a copy of `tools/desk/merge.sh`): it merges, checks, runs the gate in a worktree of its own and pushes. It refuses a new
decision that no row of `docs/research` names. The gate runs every suite with every model, 1,097 netlists (`research/frontend/corpus.py`) and both kits (`kits.py`), and stops where a verdict got worse.
Several small branches go in as one (`batch-NN`), tried with `test-suites -Dmodels=all` before their turn: two branches that are green alone can break each other.

**What 24 December taught: compare values, not consistency.** BSIM4 sent the ionised current out of the wrong end with the drain below the source, on nearly every card of both kits, for the makers' benches drive one way only. The old MOS levels were wrong for a quarter and more of random cards, a sweep ignored `.nodeset`, `.tran uic` began with charged capacitors, thirteen
defaults of BSIM4 were not ngspice's, and every one of these runs said complete. Each was found by holding results against ngspice over many random cards or decks, none by our own tests. So this goes before speed.

**In progress** (one helper each)

| Helper | What | State and next step |
|---|---|---|
| `analyses` | Models by their values: `defaults` (vdmos, HFETs, bsim2, VBIC), the diode's last 5 cards of 4,000, `mem_plus` and `voter` against ngspice's careful run | Then `kernels-old-levels`: fast kernels for MOS 1 to 3, by ngspice's own three gate charges |
| `steps` | Random cards of the bipolars (by ngspice's head where it mended 47), then **bsim4va**, vbic, bsim3, SOI | `forecast-replay` is in `main` with its line missed (29 of 60 on unseen decks; large circuits on one thread 10 of 11 for 4, on four 7 for 10). Then `forecast-progress`: the time told again after the first second of a run |
| `espice` | Operating points: `island-hold` (C14), nodes without a DC path held first and let go. `smult20` and `pc_frame` start, `digital_pll` 122 s to 4 (busy machine) | ngspice holds each point for 1 us to judge it. Then a floating gate of the old levels, whose charge depends on the path (`settle-commit` was withdrawn: a wrong oracle) |
| `solver` | `paired`: 0 V sources beside transistors make the pivots leave their order, up to 2.8 times the run | Line 1.05 on three decks. Then the transient's kept factors on `giants` |
| `rivals` | `zero-branches` (0 V branches of a card cost no unknown: 1,000 FinFETs 18.7 to 4.8 s, ngspice 5.5), `mesa-nodes`, HICUM's fifth node | Then a kernel for BSIM-CMG, line 1.7 s |
| `card` | The records of the H100's run; `card-in` is in `main` | The lead reads the levers first (`research/campaign/card/core/README.md`, section 11): long rows of the inverse, then transistors asleep. Then the price of a card in the planner |
| c6 | `uic-start`, then `periodic` (`.pss`, `.hb`, `.pac`, `.pnoise`: 630 decks right) | Then Monte Carlo from the kits' own statistics |

**Later:** the full table against ngspice 47 again, first runs counted on both sides (`research/coverage/run.py`), when the models are mended; `pairs` 86a9001d (old verdicts from single runs); the HEMTs, which lose to ngspice by 2.5 to 3.

GitHub holds `main` alone. Every branch it had on 25 December stands in the tag `archive-branches-2026-12-25`; the names and commits are in the message of its commit.

## 4. Where we stand in numbers

**Each speed here has its circuit, the share of its transistors that switch, both waveforms looked at, a turn that `timed.sh` called ALONE, and our engine's commit.** `docs/paper/numbers.tsv`
lists every speed ever published with these marks, `python3 docs/paper/numbers.py marked` those that lack one: do not quote them. *Switching*: a terminal moves by half the supply in the run.
ngspice 47 with KLU, as it comes (`bypass` off) and with `bypass=1`, the faster one counts; *open*: not raced yet, so that ratio may still fall by up to a quarter (eight circuits lost 6 to 25% on one core). On four cores its OpenMP build, both sides on the same cores of a Ryzen 9 3950X (25 December; `research/vs-ngspice/REPORT.md` section 12, `research/finfet`).

| Circuit | Switching | ngspice, 1 core | with `bypass=1` | Ours | Times the faster | ngspice, 4 threads | with `bypass=1` | Ours, 4 cores | Times the faster | Engine |
|---|---|---|---|---|---|---|---|---|---|---|
| `logic_10k`, 10,444 BSIM4 transistors of random logic, 0.36 ns | 10% | 16.2 s | open | 0.364 s | **44.6** | 14.7 s | open | 0.164 s | **89.7** | 0e6be8f4 |
| the same with SkyWater's transistors as drawn, 0.36 ns | 21% | 31.1 s | 27.9 s | 1.60 s | **17.5** | 27.0 s | 24.7 s | 0.633 s | **39.0** | 2dcd1acd |
| those to 2 ns | 58% | 90.9 s | open | 7.22 s | **12.6** | 85.7 s | open | 3.31 s | **25.9** | 0e6be8f4 |
| `logic_10k_awake`, 10,000 transistors in chains of four on one clock | 75% | 4.63 s | 4.31 s | 0.614 s | **7.0** | 2.69 s | 2.65 s | 0.185 s | **14.4** | 2dcd1acd |
| 4,000 FinFETs of ASAP7, chains of 125 | 100% | 28.6 to 31.9 s | open | 1.66 to 1.68 s | 17 to 19 | 14.1 to 16.1 s | open | 0.47 s | 30 to 34 | 13d8dee5 |
| 1,000 of them | 100% | 5.24 to 5.6 s | open | 0.41 to 0.42 s | 12 to 14 | 1.9 s | open | 0.126 s | 15 | 13d8dee5 |
| `digital_pll`, an extracted layout of 4,343 transistors | 19% | | open | | 12.3 | | open | | 24.2 | f94d8910 |

The first four stand together: no single number says what we gain at 10,000 transistors. Where all switch and the matrix is thin the kernels and the grouped assembly are left, 7.0 and 14.4 times;
the rest is ngspice's dense factor (52% of its time on `logic_10k`) and transistors at rest that are not evaluated.

**All circuits** (`research/coverage/table.tsv`, 25 December, engine 1acd50ab): 143 of 174 rows count, median 2.95 on one core and 2.75 on four, 23 and 15 lost, none wrong on our side alone. The 3 times on every
circuit does not hold yet. Over 1 s for ngspice none is lost; what stays under 3 there is mostly MOS2 and MOS3, whose kernels came after that table, and 17 of the 23 lost rows take ngspice less than 10 ms.

**In no headline:** `layout_100k` (162,890 transistors, 0.3 ns) is a start from zero and then rest: all nodes come up in its first 50 ps, and 0.2% of the transistors switch after. Its 63 and 129 times ngspice, from a busy
machine and with no volt compared, are withdrawn. **Not to be quoted yet:** `layout_rw`, the same memory writing and reading a word over 19.4 ns, is our large extracted layout at work: 95% of its transistors switch from the start, 49% after 1 ns, 12% after 5. ngspice's 3.6 hours are projected; ours 148 s on four cores, 47.5 on the RTX 3070, 20.6 on a rented H100 with 16 cores. At rest, our own before and after: a grid of a million
nodes 19.2 to 5.6 s, IBM's `ibmpg6` 42.5 to 4.1 s, 5.4e-6 V from its published solution. They are timed once more when the open optimizations are in.

**What the first machine with real cores showed.** Four cores of one L3 group are the best team for the solve, the assembly and step control: two workers in two
groups solve slower than one alone. Evaluation gains beyond a group. Past 4 cores whole runs gain little or lose, so what is left for layouts is, in this order: the
held solve on several cores (1.8x on four), set-up (`setup`), step control. BSIM4's kernel is bound by its own chains of dependence (1.4 to 1.8 instructions a cycle, no cache misses), not by data.

**Accuracy**: as ngspice to three to five digits; use decks 1.01 to 1.06 of its error over a tenth of their run; on 76 BSIM4 circuits of eight kinds against ngspice 47 (`research/kinds/README.md`) the rms error is 1.004 on the mean of 42 families, 67 within 2%. **Rings are where we are worse:** `ring_1k` 1.28 times its rms error, 0.45 mV for 0.35, from the point replay publishes (RB3).

Older tables, on GitHub's runners and on earlier engines: `research/vs-ngspice/FASTEST.md` and `REPORT.md`. The research program that the design was taken from: `research/testbed/ideas/a-timed.cpp`.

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

- `docs/research/ideas.tsv`: 847 ideas, each with its status (`find.py` counts and searches them). `paths.tsv`: the verdict on CPU and on GPU. `verdicts/`: the reasons. `16-log.md`: what was tried on which day, taken or not.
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
- The owner's coding standards: `AGENTS.md`; their skills are in the session's skill list.

**Scripts** (`tools/desk/`; the copies in use live in `spice-work/claude/work/build`, and a change goes to both)

| Script | Use |
|---|---|
| `SHARED.md` | House rules every helper agent must read first |
| `merge.sh <branch> "<message>"` | The lead's one way into `main`: merges, checks, runs the gate and the 1,097 netlists (`spice-work/conformance`, a clone of Scouren/Conformance-Suite at 4877a5c), pushes. Change it by a new file and `mv`: a running gate reads it |
| `busy.sh <command>` | Every build, test or count: on all cores but those a timed run holds |
| `timed.sh [all] <command>` | Every timing: on a group of 4 cores of one L3 (named in `$CPUS`), or on the whole machine while the builds stand still. DISTURBED is void |
| `at.sh <commit> <name>` | The timing driver of a commit into `bin/<name>`, built apart from your edits |
| `ci.sh`, `remote.sh`, `program.sh` | The gate and research runs on GitHub's machines, as before |

Also there: `PLAN.md`, the dated log up to 23 December; the older agents' briefs; `archive/`, raw notes of the research rounds.

**Timing.** Pairs only, fresh copies of both programs every turn (the pages a file sits in move the time by up to 1.39x), one L3 group. The older logs come from Xeons and
EPYCs: never compare a time across machines.

**Helpers.** Six agents work at once here without standing in each other's way (section 3). Their ids do not survive the session; give a new one `SHARED.md`, its row
and its branch. Only the lead merges, pushes `main` and VerA, and talks to the owner.
