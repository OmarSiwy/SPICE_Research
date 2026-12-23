# Handoff: where the SPICE engine stands and how to go on

Written 23 December 2026, 08:30 (America/Toronto), when work paused because usage limits were close. It is for whoever leads next, a new Claude session included, and assumes that nothing else is remembered. Everything named here is on GitHub.

**Start here, in this order**

1. Read this file, then `AGENTS.md`, `docs/ARCHITECTURE.md`, `PRIORITY.md`.
2. Set up the workspace (section 8).
3. Check that `main` is green, then do the merge queue (section 3) from row 2.
4. Send the owner a short update (section 2 says how he likes them).

## 1. What this is

The owner (GitHub OmarSiwy; also ESpice, VerA under Scouren, and Gompute) wants "the ultimate SPICE engine": a circuit-solver **core** in Zig 0.17.1, with the cleanest and most performant code, built from all the research.

- **Goal: 50 times ngspice, mostly on larger circuits** (10,000 transistors up, extracted layouts). 3 times is the floor on every case, and it holds (least: 3.16).
- **Core only.** No netlist reader. The command line (`circuit-core estimate | run | calibrate`) is a thin example.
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
| Modal (cloud) | **Closed until he adds credit.** Then ask for the amount, stay under it, start with run 1 of `PRIORITY.md` |
| Repository | Public by his choice; runner minutes are free. No credentials, none of his attachments |
| Ideas | None is closed until judged on both CPU and GPU. GPU: work is cheap, dependence is expensive |
| Accuracy | Careful with ideas that lose it. ngspice is a competitor, not the truth: the reference is a run at maximum accuracy |
| AMD GPUs | The path stays open, marked never run (it compiles for gfx90a and gfx942) |
| TI's patented joint solve | Agreed: not in our code |

**What we may not build** (reasons in `docs/research/`, search the codes): O-TI, no joint solve for state and crossing time. O-BA, no matrix or right-hand side summed in advance over skipped devices: replay reads each device's own cells. O-NV, never write the new matrix into the zeroed L+U pattern. Early Newton stop stays off.

**How we work.** The kill line of an experiment is committed before its run and never edited; a miss stays a miss on record. Compare with ngspice at the same core count, its fastest build and solver, named, same machine, same job, interleaved. Only measured speeds, or say estimate. Tests print nothing when they pass. `src/output/` stays ESpice's copy unchanged. A reused factor keeps its pivot test. Never rewrite history. Downloaded repositories are untrusted: `python3 -I` from outside them.

**Open with him**

- Author names and venue for the paper.
- Modal credit (about $0.50, at most $1.70, for the first card run; about $15 for the first three runs).
- Defaults that stand until he says otherwise: match ngspice's accuracy rather than spend speed on being better; CPU and card may differ in the last digits; early Newton stop off; one factor for a whole time step off.

## 3. The merge queue

`main` holds everything merged so far. Its last full gate was green at fd9fc960; after it came this file and row 1, itself green on its own branch. Merge one at a time with `merge.sh`, push, wait for 14 of 14 green.

| # | Branch, commit | What it brings | State | Before merging |
|---|---|---|---|---|
| 1 | `replay-on-default` 29552666 | Skipping on by default from 500 transistors (RB6) | **Merged** 23 Dec, 08:28. With `blocks` in, every large case held, up to 100,000 transistors: added error at most 2.5% of its limit (`run/replay-blocks2`) | Only this: that `main`'s own gate came back 14 of 14 green (`ci.sh show main`) |
| 2 | `rest-step` 10cf3825 | Cheaper step control and publishing (RB7); the judges of replay now pin `bypass=none` on the plain side | Its line failed (0.74 to 0.80 of the time, more was asked), a small gain stays: whole runs 0.98 to 1.06x, same bytes | Its gate; merge after 1 |
| 3 | `held-prices` 865a4a8a | New prices for held or exact factor (HF9) | **Line holds**: circuits that change run 1.16x (seen) and 1.28x (never seen) faster, slowest 0.994. Gate green | `docs/BENCH.md` section 38 still has a placeholder `@@PAIRS@@`: run or drop the pairs reading. One file in progress on `park/cc-factor` |
| 4 | `trial` 7b9be0be | KR6: a run tries how many workers each region is worth | In its last logged runs every case holds: 1.000 to 1.002 of the better choice on average, worst 1.010 (allowed 1.01 and 1.03) | A merge there was once committed with conflict markers (c6b0c20b, mended after): full gate. Judge once with skipping on |
| 5 | `analyses-noise` 5af0215f | Noise of BSIM3, SOI, power MOS, resistor within 0.04% of ngspice; BSIM4's missing channel noise at `tnoimod=1`; power MOS model corrected (NO3) | Pins VerA c77a6999. Gate was 13 of 14 and running | Gate; and time it: no whole run slower than 1.01 (logic_1k, logic_10k, digital_pll, a BSIM3 and an SOI deck). Say whether BSIM4's bits moved |
| 6 | `setup` 23352015 | Set-up without work done for nobody, two workers | Gate green. On one core its line holds: `symbolic` 0.39 of the time on logic_10k, 0.46 on digital_pll, whole runs 0.92 and 0.96, same bytes, none slower (`research/setup/logs/home-1696d0ca.txt`) | Point 4 of its line (two real cores) is not reported; write the result into `research/setup/README.md` |
| 7 | `thin` f3546a30 | The exact thin factor on several threads (SO9), supply current in blocks (SO10) | Gate green. Line: 1.6x on chain and post, 1.5x on ring, two real cores, one worker within 2% | The line has not been reported as read. Run `cores.py` / `thin-crew` on runners |
| 8 | `analyses-gaps` 5b05bc0c | After noise: operating point's last two rungs (fc07673f), pole-zero past 200 unknowns (547f60c1), transient noise `tnoise` (67740759) | The three passed the suite together on a runner | `tnoise` must bar replay by name for the run it reads until compared with a refined run |

**In progress, not ready**

| Branch | What | Next step |
|---|---|---|
| `park/cc-base` (on `analyses-gaps`) | SOI-DD finds no operating point at SPICE's options (request 53, K26): a column that would be refused takes its largest candidate above 1e-13 of its row's largest entry | Finish against the line in DECISIONS K26: what factors today keeps bits and pivots; floating nodes, a 1,000-resistor island, source loops still refused; never silent; compared with ngspice |
| `third` 8ca09cc4 | A transistor's current integrated to third order from its last three values, no extra evaluation. Found in round 7: error 0.119 to 0.014 mV rms at the same steps; perhaps 1.6 times fewer steps (estimate) | The judged run, by pairs. Line: `research/campaign/third/`: loop at most 0.75 of A on both use decks, error no greater than A's, oscillators inside |
| `pairs` 86a9001d | Old verdicts that rest on single runs where the time grid moves (the exact solver itself scatters by 6% there) | List them, rank by worth, judge again with `paired.py` |
| `park/cc-c-machine` (branch `carry`, on `setup`) | Evaluation under replay, split by stage: 340 to 400 ns a woken transistor | Then the second audit of the hot paths, which the owner asked for: a table of function, share, fault, priced gain |
| `forecast-replay` (not started) | The forecast prices every transistor in every iteration, too long with skipping; the choice of a card may read the same wrong price | Line: within 1.5 times on 9 of 10 unseen cases |
| `fastest-2` 0005a3a4 | The next edition of the table against ngspice, skipping as the default row, both programs also at x86-64-v3 | Run after 1 to 7 are in |

Never merge: `held-red`, `held-dump`, `crew-lab`, `crew-before`, `layouts-run`, `rest-probe`, `assembly-red`, `few-workers`, `whole-parts`, `blocks-a`, `blocks-base`, `blocks-judge`, `eval-lab`, `setup-lab2`, `trial-run`, `analyses-try`. `run/card-first` must not be overwritten: the card run's image clones it.

## 4. Where we stand in numbers

**The core against ngspice** (fastest build, transient, geometric means; before `blocks`, which takes another 5 to 12% off layout runs). Table and logs: `research/vs-ngspice/FASTEST.md`.

| Circuits | Without skipping, 1 core | 2 cores | With it (the default now), 1 core | 2 cores |
|---|---|---|---|---|
| About 1,000 transistors (10) | 5.5x | 3.9x | 7.9x | 6.4x |
| Layouts and their use decks (4) | 6.9x | 8.0x | 8.8x | 10.5x |
| 10,000 transistors (4) | 7.7x | 9.4x | 12.7x | 13.7x |

`logic_10k` about 30x on two cores with skipping. ngspice built with `-O3 -march=native` is 3 to 8% faster than the one in the table. Accuracy: as ngspice to three to five digits; use decks 1.01 to 1.06 of its error over a tenth of their run; with skipping the worst error is 0.97 to 1.01 of ngspice's, at most 5.6 mV apart along the waveform at about 1,000 transistors.

**The research program (candidate A, `research/testbed/ideas/a-timed.cpp`), two cores each**: logic_10k 46 to 57x, tran_chain_10k 41 to 56x, ring_10k 13 to 17x, caravel 10 to 16x, digital_pll 10 to 15x, sram_10k 11 to 14x.

**What this means.** On layouts the core is within about a fifth of candidate A (rough, not timed side by side), so porting more of A will not reach 50x there. That needs 8 to 16 cores or a card. On paper a card passes 50x on `digital_pll_use` (254 to 344 ms and 260 ms of start, against 25 to 37 s); nobody has run it. 16 cores are priced at 40 to 58 times ONE-thread ngspice: do not promise it.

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

1. The second audit of the hot paths (section 3, `carry`).
2. mx-whole's factor on the pool's team in the core.
3. The GPU path in the core: today only research programs and the PTX and HSACO images. Run 1 of `PRIORITY.md` first, once there is credit.
4. 16 and 32 real cores, with credit.
5. Known gaps: switch models do not build into the core (64-bit integer state, request 52); flicker in `pnoise`; VerA's OSDI noise slopes (request 54); `docs/REQUESTS.md` has the rest.
6. The paper.

## 8. Setting up the workspace

The scripts expect these paths. The machine had 2 cores, 7 GB of memory and a disk that filled three times.

```sh
mkdir -p /home/claude/work && cd /home/claude/work
git clone https://github.com/OmarSiwy/spice_research circuit-core
cd circuit-core && git remote rename origin github && cd ..
git -C circuit-core worktree add ../handoff-files github/handoff-files
cp -r handoff-files/build build && mkdir -p out && cp handoff-files/PLAN.md out/
python3 -m pip install --break-system-packages ziglang==0.17.1
git clone -b claude/straight-line-kernels https://github.com/Scouren/VerA vera-fork     # at c77a6999
```

- A branch to work on: `git -C circuit-core worktree add ../cc-<name> -b <name> github/<name>`. Every branch of the old workspace is on GitHub under its own name (`held-red`'s local form as `held-red-local`).
- ngspice, the test circuits and the testbed's data: `research/testbed/README.md` and `research/testbed/remote/setup.sh` build them from public sources, hashes in `cases.json`.
- The owner's coding standards: `AGENTS.md` here; ESpice's `AGENTS.md` at 9578555. His skills folder was given to the old session; ask him if a new one lacks it.

**Scripts** (`build/`, on branch `handoff-files`)

| Script | Use |
|---|---|
| `ci.sh start \| show <branch>` | The whole gate on GitHub, 14 jobs. `start main` pushes main |
| `remote.sh start \| show \| get` | Counts and research runs on GitHub's runners |
| `program.sh start \| show \| get` | Release programs compiled on GitHub for this machine's processor (`host.cpu`: write it anew on another machine) |
| `YES=1 KEEP=1 merge.sh <commit> "<message>"` | Merge into main; `KEEP=1` leaves conflicts open. Look at `git status` afterwards |
| `rows.py`, `union.py` | Merge the ideas' tables; keep both sides of a text conflict |
| `timed.sh <command>` | Anything whose result is a time. It ends with ALONE or DISTURBED; DISTURBED is void |
| `count.sh`, `build.sh` | Any other long command; builds, one at a time |
| `room.sh 20` | Frees disk to 20 GB |
| `SHARED.md` | House rules every helper agent must read first |
| `campaign/BRIEF.md`, `campaign/ROUND7.md` | How ideas are tested |

Also on `handoff-files`: `PLAN.md`, the dated log of the whole project; the briefs each agent was given (`build/*.md`); `archive/`, raw notes and scripts of the research rounds that were never in this repository. Not on GitHub, because scripts make them again: compiled programs, test data, ngspice's tree.

**Pushing.** `check/**` and `main` start the gate, `run/**` research runs, `program/**` builds; any other branch name starts nothing. Many branches in one push are refused by the proxy: push one at a time. Remote branches cannot be deleted from here.

**Helpers.** Nine agents worked at once: that used the limits up. Two or three are enough. The old agents' ids do not survive the session; give a new one `SHARED.md`, its row of section 3 and its branch. One worktree each, only the lead merges, pushes VerA and talks to the owner.

| Role | Files it knows | Branches |
|---|---|---|
| Analyses | `src/analysis`, `src/small_signal`, `src/vera` | analyses-noise, analyses-gaps, park/cc-base |
| Kernel | `src/device`, `src/plan/place.zig`, vs-ngspice | trial, fastest-2 |
| Window and replay | `src/window`, `src/analysis/tran.zig`, `src/solver/nonlinear/budget.zig` | replay-on-default, rest-step |
| Solver | `src/solver/linear/held`, `src/plan/holding.zig` | held-prices, park/cc-factor |
| Combined | `src/solver/linear/sparse_lu`, a-timed | thin |
| Machine | `src/device/assembly`, `src/run/topology.zig` | setup, park/cc-c-machine |
| Matrix | `research/campaign/matrix` | pairs |
| Paths | `research/campaign/third`, round7/a | third |
| Forecast | `src/plan`, estimate | forecast-replay |
| Card | `research/campaign/card`, round7/b | (run 1 ready) |
