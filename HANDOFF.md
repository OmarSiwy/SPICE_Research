# Handoff: where the SPICE engine stands and how to go on

Written 23 December 2026, brought up to date in the morning of 26 December on the owner's own machine (Ryzen 9 3950X, 16 cores, RTX 3070, NixOS). It is for whoever leads next, a new Claude session included, and assumes that nothing else is remembered. Everything named here is on GitHub.

**The way to the end, fixed on 27 December 2026, 15:00** (the owner: "dont reuse agents, launch new ones, so we can identify progress easily, and stop going in loops in development")

Two rules. A helper has one task, is named after it, and ends with it; the next task gets a new one. A package has one look from outside and one correction, then it is merged or left out; what else is found is a line in `ISSUES.md` and starts nothing, unless it makes a published number wrong.

| | Step | Who | Done when |
|---|---|---|---|
| 1 | The last merge before the measurement | done: gate 156, `main` 7040abab, 27 December 18:15 | done |
| 2 | The final measurement | done: `final-measurement`, all rows and a repeat of each undecided one, 28 December 00:47 to 06:41, on 7040abab | done; its page `research/final/README.md`, its tables `docs/paper/results.md` |
| 3 | The conformance suite for four programs | `four-programs` (done 27 December, 16:12): files, one run of each, causes, twenty circuits for the clock | the clock at equal accuracy is part of 3b; there is no helper `four-clock` |
| 3b | The whole conformance suite as the benchmark, on its README (the owner, 28 December, 01:10: "the benchmark should include the full conformance suite, so we can have different graphs across analysis techniques and x-axis being the circuit size, y-axis being speed and memory usage"; no GPU) | `suite-bench`, begun 28 December, 07:06; branches `suite-bench` here and in the suite (`spice-work/conformance-bench`) | One picture an analysis, both axes logarithmic: devices against seconds, and against the peak of memory. Every deck is a point; a wrong answer is no point of speed and is marked. **The suite lacks size:** 989 of its 1,101 judged decks have under 10 devices, 22 have 100 and more, all of them `.op`, `.tran` or `.ac` (`research/four/sizes.py`). So each analysis gets circuits of 10, 100, 1,000, 10,000 devices and more where it can carry them, with stored answers, as tests of the suite. `conform` also writes the peak of memory; `tools/report.py` draws; all simulators on one machine, one after the other |
| 3c | The same pictures every Monday by GitHub, written into the README by themselves, for ESPice, ngspice (its newest release, not nixpkgs' 45), Xyce, VACASK and, by the owner's word of 28 December, 08:17, `circuit-spice` too | `suite-bench` | published 28 December, 08:42: Scouren/Conformance-Suite `main` d7df34d, first whole run 52334415153 green, README written by itself 28 December 13:19 (7dfe6b8). The clone's push address is "no-push" by our own hand (24 December), against accidents: the lead pushes by the full address, on the owner's word |
| 4 | SPRack | `sprack` (done 16:17) | done: the sixth fix is Scouren's main 7f20353 (PR 95); PSpice's words are out of the reader (NL41) and SPRack reads them (`pspice`, the fork at fdf9146). 28 December, the owner's yes to three more and a release: version 0.9.3 is out (Scouren's main 8d6000c, pull request 96, release v0.9.3 of 01:35); PyPI refuses it until the owner enters the trusted publisher. The fork has the same mends in its own commits and has not merged 8d6000c yet |
| 4b | Unlike transistors: found 28 December, 10:00 (`ISSUES.md`, "slow, and by much") | `unlike-transistors`, branch of that name | first half on `main` f287cdca (28 December, 13:33, gate 161): nothing grows with the pairs of cards, the circuit is built once; second half, transistors of one kernel and unlike cards in one vector, is a package of `docs/NEXT.md`, VerA f2fa82606 published for it: on `main` ff648195 (28 December, 20:16, gate 167, UC2): by the clock `l10w.x` 0.226, a clock tree of unlike widths 0.140, `opamp_two_stage` 0.559. The two loops that grew with the pairs of cards where a kernel has inner nodes: df69b8e2. Open: those cards in one batch |
| 7 | The next speed: faster at equal accuracy from 1,000 transistors up, one core and up to eight, unlike transistors included. All six research paths came back on 28 December; the owner chose the whole table at 13:30 ("planning out the implementation so we can just pump them out") | five packages; all on `main` and ended (1cc14f34, gate 171, 29 December, 05:28; `build-runs`' last parts with gate 172); left are `small-flat` and the sizing search, both the owner's to decide | the plan, the files of each and when each is done: `docs/NEXT.md`; what each idea promised and what came: "Built from these paths" in `docs/research/INDEX.md` (the owner, 28 December: "update it as we go", so `check.py` refuses a built idea without its row). On `main` e6598c63 (gate 164, 15:35): `rep-start` (C21), `lin-hb-tables` (P16), `sens-rows` (SN2), `small-start` (KM9), the runs of a deck on the first one's tables (KR14). On `main` 0d8e62a7 (gate 165, 16:52): `cA08-mf` (P17), `hb-march` (P18), the runs of a Monte Carlo from one point (KR15), `noise-singles` (NO6). On 7cb4ef76 (18:00): `lin-noise-output` (SS16), `pac-space`, `hb-crew`, `.trannoise` by instants (P19 to P21): `build-periodic` is done. On ff648195: UC2. On df69b8e2 (21:05): KR16, the two loops of SkyWater's cards. On 6951aa25 (21:29, gate 169): `rep-fold` (FO1). On ec8e9544 (22:44, gate 170): a run copies no card (KR17). Committed by their helpers on 28 December, late, to be taken from 08:00 on the 29th: `.hb` and `.pss` fold (`build-reduced`, c1bc60e2 and after), SkyWater's unlike cards in one batch (`unlike-transistors`, UC3, 06cbd47a and after), a step's passes for small circuits (`build-small`, SC25, f384e866), the slopes of a search (`build-runs-2`, fd067739). Coming: SkyWater's unlike cards in one batch (`unlike-transistors`), what of a card's set-up hangs on what moved and the slopes of a search (`build-runs`, branch `build-runs-2`), the passes of a step for small circuits (`build-small`); asked: does `.hb` fold (`build-reduced`) |
| 7b | Research on `.tran`, `.four` and `.hb` (the owner, 28 December, 17:12) | `research-tran`, `research-four`, `research-hb`: all done, 20:05 | their tables stand in `docs/research/INDEX.md`. Proposed to the owner for building, no patent beside them: FinFETs (`cmg-replay`, `cmg-width`, `cmg-units`), `.four` and memory (`kept-cards`, `ground-row` with `wake-floor`, `four-bend`), `.hb` (`hb-order`, `hb-once`, `hb-known`). The owner decides, for active patents lie near: `ce-certify`, `four-stop`, `hb-grow`, and `hb-march`, which is built |
| 7c | The second round (the owner, 29 December, 09:20: FinFETs if within this simulator, ".pz to find them all, so research and go") | `build-finfet`, `build-replay`, `build-balance`, `pz-all`, `layout-threads`, begun 09:40; `main` 3aa94bcc (21:19) has ten parts; `build-finfet`, `build-balance`, `build-replay`, `layout-threads` and `pz-all` have ended; `quick-start` (a shorter operating point) is accepted and waits for the owner on two patents; `hb-lasting` (a period that does not last) goes on | the plan is `docs/NEXT.md`, "The second round"; worktrees `cc-<name>`. `build-replay` part 3 waits for `cmg-replay` on main; `layout-threads` gets its files after its bounds. Still with the owner: the patents, the old folder names in the history, `small-flat`, the default end of the sizing search |
| 5 | The paper | `paper`, begun 28 December, 07:50, branch `paper`; the draft stays off `main`, which is public, until the owner has read it | the owner reads it. `layout_rw` had its night: ngspice 5,171 s, 26.4 times ours, with 1.9 cores of other work beside it, so the paper says so. Leave-one-out is done (`research/leave-one-out/README.md`): no piece of fourteen can go on the mean of twelve circuits, but 14 of 228 ratios gain without one, so the paper's sentence says the mean. Open in it: those two places, and the table of the four programs (`suite-bench`), all by the final measurement's one program |
| 6 | Sizing, the owner's wish of 16:35 | `miller-opamp` (done), `optimize-call` (done): five sizes of a two-stage op-amp, score 0.1279 in 347 runs and 0.35 s, where the loop over 100,000 sizes takes 146 s and ends at 0.207; the lead's 200 drawn problems with a known answer all solved | both on `main` (230f9ee8, gate 158, 28 December 07:44); the suite's four decks are on `main` of Scouren/Conformance-Suite (fd56793, 28 December, the owner's yes) |

After the paper: what `ISSUES.md` lists, and first of all `let-go` f4af5e60 with `let-go-note`; `gate-at-zero` a7e51768 and `gate-level` 9fcbebf7 are the forms of two mends on it, whose forms on main are in (`gate-at-zero-main`, `gate-level-main`).

**`let-go` is out of the last merge (27 December, 15:28).** It finds the right point of 946 of 952 circuits with wires that only shut devices hold, `main` of 448, and it mends 0.11 V in `digital_pll`. But `.ac`, `.noise`, `.tf` and `.tran` behind a point it had to weigh still use the ordinary matrix and are told wrong, exit 0, where `main` refuses (`rivals`; the lead ran the decks on the last form: `spice-work/rivals/afloat/let-go-5ac13578`), and so is a BSIM-CMG with `nqsmod=2` (`espice`, deck 12). What it wants: the matrix behind the point weighed as the point is.

**The PC was started anew on 28 December, 18:10.** The helpers ended with it and came back whole: `SendMessage` to the name of a helper's transcript (`agent-<id>.jsonl` under the session's `subagents/`) wakes it with its memory. The night scripts and the alarms have to be started by hand. **Logs that go into the repository name no other project of the owner:** `work/build/private.sh` holds every commit against a list before it is published, `clean-logs.py` cleans what a branch brings, and a branch whose early commits had such names is taken as one commit.

**Every table that holds a folded circuit says so** (28 December, FO1): `logic_10k_awake`, `asap7_4000` and `asap7_1000` of the headlines, 15 of 159 rows of the coverage table and nearly every equal circuit of the public suite run as a few elements now. Beside each stands its number with `.option fold=0`, and curves over size are drawn on the unlike twins; the list is in `docs/NEXT.md`. The suite's README says so since 29 December (431ccfc and the commit behind it).

**Start here, in this order**

1. Read this file, then `AGENTS.md`, `docs/ARCHITECTURE.md`, `PRIORITY.md`.
2. `nix develop` (section 8). How to build and test quickly, and the performance rules: `AGENTS.md`.
3. Check that `main` is green, then go on with the queue (section 3).
4. Send the owner a short update (section 2 says how they like them).

## 1. What this is

The owner (GitHub OmarSiwy; also ESpice, VerA under Scouren, and Gompute) wants "the ultimate SPICE engine": a circuit-solver **core** in Zig 0.17.1, with the cleanest and most performant code, built from all the research.

- **Goal: 50 times ngspice, mostly on larger circuits** (10,000 transistors up, extracted layouts). 3 times is the floor on every case. **It does not hold yet.** The final measurement (section 4): 3.7 to 36 times on one core and 5.6 to 67
  on four over the large circuits, 2.3 in the median over all; none that is right is slower.
- **The core stands by itself**; a netlist reader is on top of it, in `src/frontend/` (`circuit-spice <deck>`; guide `docs/frontend/README.md`, for who changes it `docs/FRONTEND.md`).
  It uses the core as a library, nothing below imports it, and others can put their own in its place. A session of its own ("c6") builds it. 687 of 1,098 netlists with known answers are right; SkyWater's kit 158 of 179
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

**Decided on 25 December, the order to the end (the owner)**

1. "Finish the 6 optimizations, not just the 3." Done: the last, five cuts for four workers (KR11), went in on 26 December. The seventh has their yes since 26 December, 07:47; there is no eighth.
2. "Make sure we document ALL the optimizations we did so we dont remove ones by accident when cleaning up the code": `docs/OPTIMIZATIONS.md`, `docs/optimizations.py` and the ledger (`research/audit/ledger.py`); `check.py` and with it the gate fails on a row whose code is gone.
3. At the very end, before the paper, a cleanup run: the least code in the core, a clear architecture. What can go is read and priced in `research/cleanup/{analyses,run,solver,frontend}.md`. It begins with a ledger baseline of its own from `main`.
4. SPRack has ESpice as a grammar: OmarSiwy/SPRack, branch `espice-dialect`, 19af886. After the paper: the conformance suite's netlists as SPRack Python and a bench against ngspice, Xyce and VACASK (`research/four/README.md`).

**Answered by the owner on 26 December, 07:47: "yes to all"**, to the list the lead had put to them. With it stand:

- The cleanup, now: some 4,600 lines that no netlist reaches or that are slower (the chord stays); 1,656 unreachable lines of the output layer, which is frozen no longer for them; the seam for a second technique; the four optimizations with next to no gain (`research/cleanup/frontend.md`, section 2, the rows marked "go"). Its rules and who has what: `research/cleanup/README.md`.
- `AGENTS.md`: a new optimization brings its row and its guard; the sentence on techniques goes with the seam.
- Model files that no build compiles went: 15 of them; seven others and the NQS PSPs do compile and stay, off `all` and unjudged (`build/models.zig`). HiSIM2 is refused, for two compilers of its file part by up to 15 times.
- A seventh optimization, and no eighth: skipping that switches itself off where nearly all are awake. After the cleanup: vector transforms between samples and harmonics.
- SPRack: two optional slots (`oscnode`, `harms`), the branch into the fork's `main`, four fixes offered upstream.
- The final measurement: the machine is ours alone, no night has to be waited for (the owner, 26 December). It comes right behind the cleanup, with all work of our own halted. Look first whether the owner's MVM project simulates: at 07:51 that day, just as they said so, 25 of its ngspice runs were going. They are not ours to halt; ask.

**A rule for the whole codebase (28 December, 12:20): "anything independant, will run in parallel. aka whatever can run in parallel due to independency will run in parallel".** It is rule 5 of `AGENTS.md`, with its one limit: work that is smaller than what handing it out costs stays on one core, and says so with the number. Where the code breaks it is being listed by `research-parallel`.

**And, on 26 December, 07:52:** the paper's author is Omar El-Sawy. The program will be used commercially one day; the BSIM4 whose licence forbids it (`bsim4va.va`, CC-BY-NC 4.0) is "a problem for later": the owner wants to make a model of their own. Nobody replaces it or begins one; until then no commercial use of a build that has it.

**The paper is for the owner themself** (28 December, 08:35: "Dont worry about the conference, this paper was mainly for me"): IEEE form, no venue, no blinded copy, author line "Omar El-Sawy, University Researcher", its statement on AI approved. Its circuit drawings are made with CircuiTikZ, and the PDF is opened on the owner's screen when done. another project of the owner cannot be paused for our timing (the same message); the PyPI entry of SPRack comes later, by the owner.

Defaults that stand until they say otherwise: match ngspice's accuracy rather than spend speed on being better; CPU and card may differ in the last digits; early Newton stop off; one factor for a whole time step off.

## 3. The work, as of the morning of 26 December

`main` is green at 2d149d05 (11:56 on 26 December). Twenty-four merges since the evening of 25 December, each through the whole gate. Merge one at a time with `build/merge.sh <branch> "<message>"` (a copy of `tools/desk/merge.sh`; the rules for helpers are `tools/desk/SHARED.md`, read them first): it merges, checks, runs the gate in a worktree of its own and pushes. It refuses a new
decision that no row of `docs/research` names. The gate runs every suite with every model, 1,098 netlists (`research/frontend/corpus.py`), 1,548 spellings, drawn decks and three kits (SkyWater, gf180, IHP), and stops where a verdict got worse or an answer moved. Small branches go in as one (`batch-NN`, by `take.sh`).

**What this night taught.** Every mend was tried by a *stranger*, one who had not read its code, and six were stopped by one (two forms of `given-first-guess`, `settled-harmonics`, `current-rounding`, `makers-words`, `handed-positions`), though their own tests, thousands of runs, GitHub and the lead's reading had found them good. So: nothing goes to `main` before a stranger; a change that turns a loud stop into an answer needs one most, and a judge for
what must stay refused; two that judge should look at different circuits; the lead runs the deciding deck by hand. And: "the same bytes" counts only runs that gave an answer.

**What went in, by theme** (each with its row in `docs/research/16-log.md`)

| Theme | What | Where |
|---|---|---|
| Starts from given volts | A latch keeps the state its `.ic` gives: 2,761 runs, 0 wrong; before 194, ngspice 525 | C12, `latches.py` |
| Time steps | Short events in long runs, pulses that count whole, runs that never ended, a switch that turns without rest; a solve ends at rounding only where every device stands as its last slope foretold | SC18 to SC24 |
| Noise of the models | Four faults, two of them VerA's: 18 families with a source to ground (PSP and IHP, BSIM-CMG, HICUM, MEXTRAM), conditions, MOS2 and MOS3; within 0.001% of another compiler on our own texts | NO5, VerA 80205dd3 |
| Periodic | `.pac` and `.pnoise` choose their harmonics, every `.hb` is run once in time and compared | NL35, P15 |
| The reader | POLY, TABLE, PSpice's words, nine makers' op-amps, IHP's kit from its own files, `.ic` in subcircuits, `N` | NL33 to NL37 |
| At rest | BSIM1 to 3 by the slope of their current; every kind held to 4 k T Re Z; op-amps whose inner currents cannot stand still for rounding | `tests/at_rest.zig`, SC18 |
| Speed | Five cuts for four workers: `drawn_10k` 0.966 to 0.971, `logic_10k` 0.988 | KR11 |

**Known faults of `main`**, each with its deck

| Fault | Loud? | Who has it |
|---|---|---|
| **A group of nodes joined by small ohms and held by almost nothing is told a wrong level at rest, or drifts from it in a run.** One cause: the last digit of G a - G b is larger than what holds the group. A gate that only capacitors hold, 5 milli-ohm in its wire: 595 of 1,000 plain stages off by over 2 mV at 1 fF, 228 at 10 fF, 61 by over 0.5 V, one at 338 million V (`research/stranger/operating_point/gate_level.py`); every node held, by 1e9 to 1e16 ohm beside micro-ohms: 144 of 3,996 wrong, one at -2.57e16 V for 11.96; runs: 97 of 8,546, ngspice alike (`research/rounding/island352.cir`, `island974.cir`) | **silent**, or beside the warning that a node floats | `solver`, before all else since 13:32: the sum of the group's rows, formed without differences, in place of one of them; until then such a point is to be refused, never told |
| A formula's exponential on a node over 26 V is taken for converged while it creeps: 87 of 600 drawn ones, in part in ngspice too | silent | a lead, two forms tried: none wrong with either, but 5.5% more instructions on decks with a formula where the line was 2%. The owner has been asked on 26 December whether they want it at that price |
| A wire that only capacitors hold, with unequal resistors in it, may be told at 0 V where its charge says 5: 1,966 of 7,500 lone wires down to micro-ohms, 29 of 4,000 with a layout's values | **silent** | mended on `let-go`, none of 7,500 left; held by one loss: a node held by a real 1e13 ohm and more loses its point (`sprack`'s no) |
| An amplifier written as a formula that saturates (tanh, limit, min/max), with a feedback capacitor and a floating input, has no operating point from a loop gain of 3 | loud | `solver`, next |
| Op-amps at rest at print steps of a picosecond, seeds 693 and 107 (`research/stranger/transient/sixkv`) | silent | the current of a small capacitor formed as ngspice forms it: a lead |
| Packets of picoseconds behind a transmission line | silent | a lead with half its cause: `lines.zig` keeps no second point of a line's history within ten shortest steps |
| A resonator struck by an edge of a nanosecond in a run of 40 s rings 18 to 30% off | silent | a lead: the step of the rest before is still in the error test's reckoning |
| An `on` typed on a switch is forgotten by what follows a `.tran ... uic` | silent | NL12 names it |
| A formula with exponentials has no operating point where two infinite numbers meet (tanh or softmax written by exponentials), where a logarithm is taken of one (`ln(1+exp(x))` past 709), where a product of two exponentials overflows and neither does alone, or where an argument stands within ln(steepness) of 709: 619 of 1,694 points in `research/frontend/steep.py` once `exp-bound` is in (861 before it), none wrong | loud | the second session's; the guide says how to write tanh and softplus instead (NL39) |
| A leaking gate of 6 nm behind its own resistance; the pnp ring from 1.7 to 2.2 V; an `.hb` of 64 harmonics on 1 fF that takes 20 s to give up | loud | leads |

**As it stands on 26 December, 17:45.** `main` is fa0a0c51 (gate 153). The cleanup is through but for `solver`'s part; its account is `research/cleanup/CLOSING.md` (src 57,902 to 54,145 lines, the program 52.65 to 47.39 MB, 13 of 540 rows of the register marked as taken out). The seventh optimization (`rested`) is in: 0.85 to 0.91 of the time on two of three circuits a user would type, 1.00 on the third.
Gate 154: `quiet-probe` (the eighth, the last), on batch-109. Gate 155: the second session's `probe-saved`, `warm-four` (four models no deck could name), `quiet-shunts` (`.option rshunt` made noise of its own: 1.41 times at 1 Hz in one deck, silent on main). `solver`: `let-go` (the wrong level of a wire on capacitors or on a leak; its table below; a new way since 14:43, which weighs the wire by what enters it from outside; one real layout,
`digital_pll`, a headline, has a wire 4.8 mV off on main in silence, node n1793, and a net behind it 0.11 V off (n1614: 0.379 V for 0.490, ngspice 47 0.493), at rest and in the first nanosecond of its run: its numbers are taken anew behind `let-go`; `pc_frame` is right, the first word on it was the new way's own fault with MOS2's charge), then `dissection-stays` (package 2 without the dissection's removal), then `clean-solver-2` and `-3`, the torn solver only by rule 9's measure. SPRack v0.9.2 is released; a fifth fix waits for the owner's word. A gate that stopped at its lock alone is published by `release.sh`.

**let-go, 27 December, 14:35.** Head 5ac13578 (`solver`). `sprack`: yes (wires with a weak leak 3 silent of 5,000, main 1,366; 20,000 of `floating_nodes.py` clean; decks in `spice-work/saved-2026-12-27/sprack-let-go`). `espice` holds it for one thing: a BSIM-CMG with `nqsmod=2` on a floating gate, which main refuses, is answered wrong in silence; a refusal is enough. 34 of 2,700 points that main finds are refused, loudly: one hour's look. The numbers of `espice` and `rivals` are still to come. With its merge the `* known:` lines of decks 1 to 5, 7 and 8 and the five seeds in `KNOWN` of `floating_nodes.py` go.
**Behind it, silent before slow:** (1) a BSIM4 gate that only capacitors hold told 0 V where its charge says the supply, 130 of 1,526 plain stages, on main more; (2) `gate-level` (`vera`): idle resistors choose the state in 25 of 150 circuits, 0 with the mend: ten parts a step, one half sentence in the warning that is there; onto let-go; (3) nqs.cir, two resistances in a row, 0 V for 1.137; (4) `dissection-stays`; (5) a `.tran` that leaves its point where micro-ohms stand on femtofarads.
**batch-111** has `espice-records-4` and `hisim2-row`; next `level-68` (HiSIM2, e0d32bb1, conflict in docs/REQUESTS.md alone; stranger `rivals`), `mesh-asked`, `start-at-once`.


**The owner's answers of 27 December 2026, 13:25**, to the lead's list:
- A deck runs at once, without a forecast, unless its transient is long; the choice of threads after a calibration is mended with it (KR7 changes): `start-at-once`, by `steps`.
- ngspice may have its whole run of `layout_rw`: "right now is the night". Begun 13:27 in two settings, `work/final/night`. **Ended 15:37 and 15:43, the first whole runs ever: 7,795 s as it comes (KLU; 7,608 s of the processor, 6,408 of them factoring), 8,208 s with `bypass=1`**, one core each, beside other work on other cores. 7,795 s is the one to quote (`research/final/night/`).
- The machine is "not fully to yourself": the final measurement runs beside other work, in turns with a copy, and nothing of theirs is halted.
- The fifth SPRack fix goes out and is merged: Scouren/SPRack 94, then into the fork's `main`.
- openvaf-r's lost term is not reported; it stands in `ISSUES.md`.
- "I only want to be able to read 1 dialect the ESpice Dialect": no word of HSPICE's or PSpice's enters the reader any more, other programs' netlists come by way of SPRack; what is in today (NL34 and some of HSPICE's names) is listed by `sprack`, and its removal is put to them.
- The four-program bench: asked what "four dialect files" means; told that our reader reads one language and SPRack writes the others' files. **14:20: "now"**: `sprack` writes the conformance suite as SPRack Python and from it the netlists for circuit-spice, ngspice, Xyce and VACASK (`spice-work/four`); the clock comes behind the final measurement.
- 14:20, "yes" twice: PSpice's words (NL34, some 70 lines) go out of the reader as soon as SPRack writes such netlists into ours, held by the nine makers' files; and a sixth SPRack fix, Xyce's smooth switch, goes out as the five before.

**27 December, 13:35.** All helpers but the second session (closed at 13:25; the lead holds its branches: `warm-four` 9d11c03e, `level-68` ec613707) go on after the weekly limit of the evening before. Gate 155: batch-110 with `floating-state` 50837a34 (behind `espice`'s word) and `warm-four` (behind `rivals`'). Of 123 circuits compared with ngspice at
every node (`work/final/nodes.json`) ten stand apart at the start: `digital_pll`: ngspice's start is not at rest (its `optran` stops at 10 us, those nets take 10 ms) and ours is right but for the net behind n1793; `caravel_clocking`, 1.2 V apart, is open: the lead's test of 3 ns is too short to say that both points hold, `steps` runs 10 ms.
Gate 155 is through: `main` is bd40fd90 (14:23).

**For the final measurement (found by `steps` in the records, 26 December).** No headline of section 4 ran as a user gets it: all went through `vs-driver` with `workers=` by hand and the bench's compiled-in machine file (a rented Xeon), a card and `window=12` pinned by hand for `layout_rw`; two calls are on no record (its 148 s on four cores among them).
So: every headline through `circuit-spice` as typed, with an empty data folder; beside it `threads=1` and `threads=4` against ngspice on as many cores; the driver's number beside them as the engine's own; the caption says which, and the reading of the deck is in the user's number. `circuit-spice` has no word for a card: a number of a card is the engine's and says so.

**A fault of the calibration, with the owner:** `circuit-core calibrate`, which the command itself recommends on long runs, times 1 and all 32 threads, and on this machine the command then picks 32 on seven of seven circuits where the shipped prices pick 4; on four large ones that is 1.03 to 1.32 times slower (two disturbed windows). `layout_100k` wants 8 (16.5, 9.5, 6.2 s with 1, 4, 8; more was never timed). The cause beneath it: the engine's own rule lets a transient wake eight at most (KR7), but `circuit-spice` pins the count it picks, and a pin is not held to eight.
The mend is some ten lines: a group of cores that share a cache, perhaps two groups, among the counts timed and offered. Its measure, set before any code: a freshly calibrated machine picks within 5% of the best on the seven and on `layout_100k`, and never slower than today.

**The way to the end:** the cleanup, by the owner's yes, branch by branch behind `rivals`' word (`research/cleanup/README.md`, judged by `research/cleanup/judge.py`). Its first package is in ae7444d4: 3,022 lines of `src`, 603 of tests, 15 model files; no byte moved, 53 of 114 ledger lines fell and none rose, 0.994 of the time on two large circuits. 2d149d05 brought IHP's resistors and varactor, VerA at 54b611d9 and charge amplifiers with a floating input. Next, each a gate of its own: `wire-at-zero`, `clean-run-2` (inverted solve forms, nested dissection, relaxed supernodes), `rested` (the seventh optimization), `clean-solver-2` and `-3` (dense LU as a member, the torn solver; three operating points move by under a hundredth of a tolerance, and a thick array gets slower), `clean-reader`. With the owner's yes of 12:02 also: the device interface without what nobody uses (`clean-values`, 3.7 MB; eight declarations of `contract.zig`), and the probe's clock out of the user's command (some 15% on small circuits, the eighth optimization and the last of this round); then nothing new; the cleanup when the owner has answered, guarded by the register, the ledger, the clock and `research/stranger/transient/netlists.py` (467 netlists on two programs in 40 s, byte for byte, exit 1 where one moves); the final measurement on a machine alone (`timed.sh all` halts what is ours; ten turns; ngspice at its fastest right setting; its whole run of `layout_rw`; many workers on a crowded machine; the sidebands' clock); the
paper (`docs/paper/`); then the bench of four programs.

GitHub holds `main` alone. Every branch it had on 25 December stands in the tag `archive-branches-2026-12-25`; the names and commits are in the message of its commit.

## 4. Where we stand in numbers

**The final measurement, 28 December 2026, engine 7040abab** (`docs/paper/results.md`, `research/final/README.md`; `docs/paper/numbers.tsv` lists every speed ever published and says which may be quoted, `python3 docs/paper/numbers.py marked` those
that may not). Whole processes, ngspice 47 at its fastest setting that is right, in turns, each answer held against a careful run by both programs. *Switching*: a terminal moves by half the supply in the run. *Range*: two passes did not decide it; quote both with their spread.

| Circuit | Switching | One core | Up to four | As typed | |
|---|---|---|---|---|---|
| `logic_10k`, 10,444 BSIM4 transistors of random logic, 0.36 ns | 10% | **36.4** | **67.3** | 56.4 | decided |
| the same with SkyWater's transistors as drawn, 0.36 ns | 21% | 20.3 | 40.2 | 34.7 | range |
| those to 2 ns | 58% | **13.2** | **25.6** | 24.3 | decided; four cores rest on one turn of ngspice's |
| `logic_10k_awake`, chains of four on one clock | 75% | **6.4** | **13.2** | 13.6 | decided |
| 4,000 FinFETs of ASAP7 at the cheapest setting with the right delay | 100% | 14.6 | 20.2 | 19.9 | range |
| 1,000 of them | 100% | **11.0** | **13.8** | 13.8 | decided |
| `digital_pll`, extracted, 4,343 transistors, settled; from its start | 19%; 7% | **10.3**; 3.7 | **18.6**; 5.6 | 16.4; 5.5 | decided; from its start 124 nodes stand elsewhere, one by our fault |
| a grid of a million nodes at rest | | 5.9 | 8.4 | 8.4 | range |
| IBM's `ibmpg6` at rest | | 10.0 | 10.8 | 10.9 | range |
| `layout_rw`, 162,890 extracted transistors, 19.4 ns: 195.5 s, 140.9 on four, 131.9 as typed | 95% starting, 12% after 5 ns | 39.9 | | | ngspice's 7,795 s ran beside other work: too high by an unknown part until it has run alone at night |

**All circuits:** 159 of 174 rows measured, medians 2.28 on one core, 2.44 on up to four, 2.29 as typed: **the 3 times on every circuit do not hold** (90 of 154 are under it, mostly those that ngspice does in under 0.05 s). Two are lost
for a wrong answer, `logic_1k_line` and `buck_converter` (`ISSUES.md`); none that is right is slower. The older table, `research/coverage/table.tsv`, is of 25 December.

**In no headline:** `layout_100k` is a start from zero and then rest; its 63 and 129 times are withdrawn. `logic_10k_mos1` is right by a hair.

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
