# Verdicts: tests, bench and foundation

### D-F2 Lane family generic over its scalar: TAKEN

- **What it is.** `Lanes(T, W)` with T f32 or f64, so precision is a type parameter per kernel.
- **Reasoning.** One lane family serves f32 and f64, so a preconditioner in single precision is a type argument and not a second copy of a kernel. The torn mesh factor (N2) and the f32 replay bodies use it. Refusing it would have meant widening every kernel body later.
- **What it assumed.** That single precision is wanted only inside preconditioners. Still true: round 5 closed f32 iterates.
- **What would improve or reopen it.** None.
- **Evidence.** Compile-time fact; f32 path exercised by the torn mesh factor and the f32 replay tests. Best number: no number. [DECISIONS F2](../../DECISIONS.md#foundation). Code: `src/base/core/lanes.zig`.

### D-F4 GPU kernel parameters as one by-value block (T1): OPEN

- **What it is.** Would let the build generate each GPU entry instead of writing it out by hand (31 entries today).
- **Reasoning.** Zig cannot generate a function's parameter list, so each GPU entry is flattened by hand and checked at compile time against its declaration. The alternative, one struct passed by value, would let the build generate every entry. It was refused because no driver had been run with a block that size. Round 3 emitted PTX with one 200-byte parameter and never launched it, so the reason is an untested doubt, not a failure.
- **What it assumed.** Five models with a few outputs each. A production model has 24 to 142 outputs, where hand-written lists stop being reasonable.
- **Lesson.** Two ideas (F4, D6) were refused for the same missing five-minute test, and no later GPU session ran it.
- **What would improve or reopen it.** In the next card session launch one kernel with a 200-byte block and compare its bits and launch time with the flat form. Kill: a driver refuses it, or a launch costs over 1 us more.
- **Evidence.** Refused because no driver was ever run with a 200-byte by-value argument. Best number: no number. [DECISIONS F4](../../DECISIONS.md#foundation), [DECISIONS D6](../../DECISIONS.md#devices). Code: `src/exec/launch.zig`.

**2026-12-22, campaign (machine).** Not now. Taken up with the first card session that launches our own entries: one launch with a 200-byte block. The campaign's card runs use hand-made entries. [report](../../../research/campaign/machine/REPORT.md)

### D-F8 SASS embedded beside PTX: TAKEN (one idea with R4-SASS)

**2026-12-22, campaign, both paths.** One idea with R4-SASS, taken by its measurement: 503 to 588 ms from PTX against 0 to 9 ms.

- **What it is.** Machine code per card so a run skips the driver's compile.
- **Reasoning.** Only PTX is built so that the build does not need `ptxas`. That is right for a core whose card kernels are small hand-written models. For BSIM4 round 4 measured 14.5 s (and 49.5 s for PSP103) to compile PTX at first load against 3 to 9 ms with embedded machine code, so a production model shipped as PTX is unusable.
- **What it assumed.** No production model on a card.
- **What would improve or reopen it.** Build machine code per card architecture with the first BSIM4 entry (PLAN step 5, GPU path). Kill: none, the numbers are measured.
- **Evidence.** In this core only PTX for sm_75 and one HIP target is built; the research measured SASS on cards. Best number: 3 to 9 ms to load SASS against 14.5 to 49.5 s from PTX (round 4, prototype). [DECISIONS F8](../../DECISIONS.md#foundation), [DECISIONS ML4](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: missing; PLAN 5 GPU path.

**2026-12-22, campaign (machine).** Not now. One idea with R4-SASS, which the card batch measured: 0.50 to 0.59 s from PTX for the straight-line BSIM4. [report](../../../research/campaign/machine/REPORT.md)

### D-O2 Output layer taken whole from ESpice: TAKEN

- **What it is.** Writers for raw, CSV, PSF, Touchstone and the `.meas` passes, byte-identical.
- **Reasoning.** The output layer is ESpice's, unchanged, with six of its core files cut out as the boundary. Stubs would have been new code with no oracle; taking all fifteen files would have made ESpice's request format part of this core. A round-trip suite was seen red on eight mutated writers before it was trusted.
- **What would improve or reopen it.** Nothing to win here; output is outside the hot path.
- **Since 26 December 2026** it is cut to what a deck can reach, 1,874 code lines fewer ([DECISIONS O10](../../DECISIONS.md#output)); the bytes are the same.
- **Evidence.** Round-trip suite red on eight mutated writers. Best number: no number. [DECISIONS O1](../../DECISIONS.md#output), [DECISIONS O7](../../DECISIONS.md#output). Code: `src/text/output/`.

### D-B8 Bench checks 1 against N workers on every run: TAKEN

- **What it is.** Counts and items must match or the bench stops.
- **Reasoning.** Counts of calls and items are exact, so they are compared and never timed. A count that moves between 1 and N workers is a bug found without a clock.
- **What would improve or reopen it.** None.
- **Evidence.** `error.CountsMoved`. Best number: no number. [DECISIONS B8](../../DECISIONS.md#the-bench). Code: `bench/bottleneck/measure.zig`.

### mach-copies A timed program is copied afresh every turn: TAKEN

- **What it is.** `research/audit/ab.py` copies both programs to new files before every turn of a pair.
- **Reasoning.** A change of nine lines read 1.25 to 1.36 times slower on three decks and 1.05 and 1.08 on two, in every pair, with ranges of a percent or two. Its driver copied with `cp` was not slower at all: 2.38 G cycles against 3.31 on `ring_1k`, the same instructions. The file kept its speed for as long as it stayed in the page cache; dropped from it and read again it ran at 2.54.
- **What it is not.** Not the L2, which was the first suspicion (16 page colours): on a copy that was 1.16 times slower in nine pairs of nine, code missed the L2 3.6 M times against 3.4 M. Not the TLB, not the op cache: equal. Instruction fetch missed the L1 18.4 M times against 0.32 M, so lines came from the L2 late and not ahead of time. The models' kernels are 50 to 110 KB of straight code, past the 32 KB of the L1.
- **Not known.** Why one file and not another. That it is the physical pages is inferred from the page cache's part in it. One slow copy among 51 in one hunt; in another two that were slow for a second and never again, which was something else on the core.
- **Lesson.** Pairs protect against a machine that drifts, not against two files that differ. *Do:* a surprising ratio with a tight range is copied and read once more.
- **What would improve or reopen it.** Kernels under 32 KB, or a program's text on huge pages.
- **Best number.** 1.39x between two files of the same bytes (measured, Zen 2). **Where:** [research/rest](../../../research/rest/README.md), [zen2-slow-copy.txt](../../../research/rest/logs/zen2-slow-copy.txt).

### D-B4 Weakest region: share times distance from ceiling: TAKEN

- **What it is.** Names where to work next instead of the largest region.
- **Reasoning.** The largest region is often at its limit already; the useful name is the region that is both large and far from its measured ceiling. Score: share x (1 - ceiling / median), only for regions over a tenth of the run.
- **What it assumed.** Ceilings were another machine's (0.4 ns a pair, a laptop), and most regions have none. BSIM4's evaluation had no ceiling, so the bench printed it as large and never as wrong.
- **Lesson.** A bench without a ceiling for its largest region cannot say it is 12x too slow. ngspice's own time per evaluation (466 to 695 ns) was the missing ceiling, and the 76 ns kernel is the next one.
- **What would improve or reopen it.** Write the kernel's rate into the machine file as the ceiling of `evaluate`.
- **Evidence.** Ceilings come from another machine's rates (B5). Best number: no number. [DECISIONS B4](../../DECISIONS.md#the-bench), [DECISIONS B5](../../DECISIONS.md#the-bench). Code: `bench/bottleneck/report.zig`.

### D-F7 Closed set of lane widths: TAKEN

- **What it is.** The machine file picks 1, 2, 4 or 8 per kernel.
- **Reasoning.** Width is chosen per kernel at run time from a closed list, so bodies compile once a width and the width-1 body checks the others. Round 4 refused width 8 as a default because a body with a scalar `log1p` lost at 8.
- **What it assumed.** Kernels that call math functions lane by lane.
- **What would improve or reopen it.** The new model kernels are branch-free with table-free `exp` and `log` and run 8 wide. Re-measure the default width per kernel after they land; keep 4 where 8 gains under 5%.
- **Evidence.** Width 8 against 4: 1.24x on arithmetic, 1.04x with `exp`, 0.81 to 0.91x with scalar `log1p` (r4). Best number: 1.24x (measured). [DECISIONS F7](../../DECISIONS.md#foundation), [build brief, 3. Decisions taken](../sources/lead/circuit-core-build-prompt.md#3-decisions-taken). Code: `src/base/exec/run.zig`.

### D-HG Hot-path gate: TAKEN

- **What it is.** `zig build hotpath` runs every circuit and analysis and counts allocations, faults, bytes a worker.
- **Reasoning.** The first gate only checked results, so allocations inside a step, page faults and scalar code went unseen until an audit counted them. The gate runs six circuits under every analysis and counts them; the count of failures may only fall.
- **Lesson.** Its four decisions (HG1 to HG4) are cited in the code and exist nowhere. See the lesson on dangling decisions.
- **What would improve or reopen it.** Write HG1 to HG4 down from `tools/hotpath/main.zig` and `gate.py`.
- **Evidence.** Decisions HG1 to HG4 cited, never written. Best number: no number. [PLAN, Step 0](../sources/lead/PLAN.md#step-0-a-clean-base). Code: `tools/hotpath/`.

### D-F13 Assertions proved by death cases: TAKEN

- **What it is.** A small program is expected to abort once a case.
- **Reasoning.** A panic ends a Zig test, so "this assertion exists" can only be shown by a program that is expected to abort. One run a case, checked for the message.
- **What would improve or reopen it.** None.
- **Evidence.** A Zig test cannot catch a panic. Best number: not a speed item. [DECISIONS F13](../../DECISIONS.md#foundation). Code: `tests/asserts.zig`.

### D-F20 Codegen verdicts pinned: TAKEN

- **What it is.** The build compares a kernel's machine code with a hand-written twin.
- **Reasoning.** A script compares the machine code of an abstraction with a hand-written twin and the build pins the verdict. An earlier version accepted "more instructions but some packed" as good, so a residue passed.
- **Lesson.** The pairs pinned are the solver's and the five toy models'. The kernel that takes 80% of a run, the BSIM4 evaluation, has no pinned pair, which is how a scalar 1 us evaluation stayed unnoticed by the gate.
- **What would improve or reopen it.** Add a packed-width check for the model kernels (PLAN step 0 gate already asks for it).
- **Evidence.** A compiler upgrade that moves a verdict fails the tests. Best number: `y = A x`, sample and sum bodies IDENTICAL. [DECISIONS F20](../../DECISIONS.md#foundation), [DECISIONS V8](../../DECISIONS.md#the-review). Code: `tests/codegen.zig`.

### D-BA7 Assertions that scan are guarded: TAKEN

- **What it is.** `std.debug.assert` evaluates its argument in ReleaseFast.
- **Reasoning.** `std.debug.assert(f(x))` calls `f` even in a release build, because the argument is evaluated before the call. Checks that walk a whole plane therefore ran in the shipped code. They are now guarded by `std.debug.runtime_safety`, and the style check refuses an unguarded one.
- **Lesson.** An assertion is free only if its argument is.
- **What would improve or reopen it.** Assertions over lanes stay unguarded by eye; a wide batch (64 lanes) makes those loops cost.
- **Evidence.** Whole-plane scans ran in the shipped build until round 5. Best number: no isolated number. [DECISIONS BA7](../../DECISIONS.md#round-5-step-0-a-clean-base). Code: `tools/check_style.py`.

### ES06-29 Judge hard starts over a sample of perturbed runs: TAKEN

- **What it is.** Repeat with gmin moved within 1% and compare distributions.
- **Reasoning.** Whether plain Newton converges in 98 or 101 iterations is chance on some circuits, and a limit of 100 turns that into a factor of two in time. One run of one deck then "proves" any change good or bad.
- **Lesson.** ESpice threw away several timings before finding this.
- **What would improve or reopen it.** For every claim about a start, run 30 copies with `gmin` or the sources moved within 1% and give the spread. Cheap; add it to `compare.py`.
- **Evidence.** One deck's plain Newton needs 75 to 139 iterations with the limit at 100: 11 of 30 perturbed runs fell to the ladder, 6.9 s against 4.3. Best number: a test method. [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings). Code: missing.

**2026-12-22, campaign (machine).** Take. The testbed already found it needed: cold starts of `ring_*` and `op_mesh_*` move by 3x with the order of nodes, and are marked chaotic there. The same rule belongs in compare.py: no claim about a start from one run, 30 with gmin moved within 1%. [report](../../../research/campaign/machine/REPORT.md)

### T-Red See a test fail before trusting it: TAKEN

- **What it is.** Every new test is first run against a deliberate break.
- **Reasoning.** A test that was never seen failing may test nothing. The rule caught a tolerance that hid a one-ulp fault and a comparison of a build mode that changed no bit.
- **What would improve or reopen it.** None.
- **Evidence.** Caught a 0-valued `+ 0`, a one-ulp library fault, eight wrong writers. Best number: not a speed item. [TESTING, Testing](../../TESTING.md#testing). Code: `tests/`.

### T-Gap A stub is an expected failure: TAKEN

- **What it is.** One table of checks that must fail as listed.
- **Reasoning.** A missing body stays visible because its check must fail in the way the table says. When it passes, the run turns red until the row goes.
- **Lesson.** "Built" then came to mean "its check passes", and A6, N2, B5, the solve forms and the shared factor all passed while no user could reach them.
- **What would improve or reopen it.** Add a column: the session that reaches the body without a pin.
- **Evidence.** But three gaps closed on hand-made fixtures while no analysis could reach the body (A6, N2, B5). Best number: not a speed item. [TESTING, Known gaps](../../TESTING.md#known-gaps). Code: `tests/known_gaps.zig`.

### T-Shuffle Same circuit, other numbering: TAKEN

- **What it is.** 100 random declarations must cost within 1.3x and give one answer.
- **Reasoning.** Real netlists come in the extractor's order. The rule: 100 random numberings cost within 1.3x of each other and give the same answer.
- **Lesson.** One failing prototype and one 50x slower solver were invisible in the order our generators write.
- **What would improve or reopen it.** None.
- **Evidence.** Found a 50 times slower mesh and wrong voltages in a prototype. Best number: 1.3x spread allowed. [TESTING, Bug classes](../../TESTING.md#bug-classes-oracles-files). Code: `tests/numberings.zig`.

### T-Codegen Assembly checks for the kernels that dominate: TAKEN

- **What it is.** See D-F20.
- **Reasoning.** The supernodal factor, the three solve forms, GMRES's lane steps, the integrator's bounds and the bypass have no hand-written twin, and the review left them as "the remaining work".
- **What it assumed.** That bitwise equality to width 1 is enough. It proves the answer, not that vectors are used.
- **What would improve or reopen it.** Do not write twins. Count packed against scalar instructions in each hot function and fail under a floor.
- **Evidence.** Review R16 lists the bodies with no pinned pair. Best number: no number. [REVIEW, Should fix](../../REVIEW.md#should-fix). Code: `tests/codegen.zig`.

**2026-12-22, campaign (machine).** Take. Take it as a check at run time too. The gate counts vector instructions in the code; the 8-wide kernel was there and the plan ran the 4-wide one for a day. Print and test the width each kernel ran at. [report](../../../research/campaign/machine/REPORT.md)

### BN-Probe A ledger for workers that no longer stop between stages: TAKEN

- **What it is.** Charge each worker's own time to its stage.
- **Reasoning.** "One region per stage, opened by the spine" works while all workers do the same stage together. With one parallel region an analysis, worker 3 may assemble while worker 5 evaluates, and there is no spine between them to open anything. The rule "a stage no region names means the architecture is wrong" then condemns the faster design.
- **What would improve or reopen it.** Let each worker keep its own row of nanoseconds a stage (the ledger already has a block per worker) and add a region for waiting at a barrier. Counts stay exact. Test: worker times plus waiting add up to workers times wall within 3%.
- **Evidence.** Regions are opened by the spine around a stage every worker runs together; PLAN 1B fuses evaluate and assemble inside one parallel region. Best number: about 33 ns a region call today (core). [ARCHITECTURE, 3](../../ARCHITECTURE.md#3-the-spine-of-one-query), [PLAN, Step 1](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: `src/base/probe/`.

**2026-12-22, campaign (machine).** Take. Needed as soon as workers stop meeting between stages, which is what every design now in the race does. A row of nanoseconds a worker and stage, and one for waiting; they must add up to workers times wall within 3%. [report](../../../research/campaign/machine/REPORT.md)

### D-Docs Decisions cited in code and written nowhere: TAKEN

- **What it is.** K24, K25, OR2 to OR5, PA2, PA3, PA6, HG1 to HG4.
- **Reasoning.** Code merged from three stopped sessions cites 13 decisions that are in no document, and prices nested dissection from "BENCH section 23", which is about bug fixes. The measurements behind the tile threshold, the relaxed supernodes, the ordering's quality against METIS and the 32-point segments are lost or live in code comments.
- **Lesson.** Every gate was green. No gate reads a citation.
- **What would improve or reopen it.** Twenty lines in `tools/check_style.py`: collect ids cited as `DECISIONS X` and fail on one that has no entry; the same for BENCH sections. Then rebuild the lost entries from commits a238dbf, 8bf030e, 5d61a87, 88b25c7, e39b476 and b286d75 by rerunning `research/factor` and `research/ordering`.
- **Evidence.** Their builders' sessions stopped before the documents; the merge at b0c0b7d passed every gate. Best number: not a speed item. [DECISIONS K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `tools/check_style.py` could hold it.

**2026-12-22, campaign (machine).** Take. Still true today: K24, OR2 to OR5, PA2, PA3 and PA6 are cited in the code and have no entry in DECISIONS.md. Twenty lines in tools/check_style.py. It would have caught lesson 18 on the day. [report](../../../research/campaign/machine/REPORT.md)

### r5-critic A second audit by people who built none of it: TAKEN

- **What it is.** Repeat the hot-path audit and judge every row of the fidelity table again, by someone who wrote none of the code, on shuffled inputs and circuits the builder did not choose.
- **Reasoning.** Each independent check so far found a wrong answer its author's tests missed: S1's wrong voltages on 5 of 9 shuffled numberings, the kernel that turned NaN into a current, the missing sign rule of replay, the row-summed step bound.
- **Improve or reopen.** Plan step 6. The shuffled inputs and busy cases are built (T-Shuffle, NG-Busy); the audit itself is not done.
- **Evidence.** [PLAN step 6](../sources/lead/PLAN.md#step-6-check-it-again), [r5 check, 1.](../sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan). Added 2026-12-22 by the check: no row, verdict or topic held it.

**2026-12-22, campaign (machine).** Take. Each independent check so far found a wrong answer its author had not: wrong voltages on shuffled numbers, NaN into a current, replay's sign rule. Today again: this batch found by reading the plan that the 8-wide kernel runs 4 wide. After the architecture is chosen, before the paper. [report](../../../research/campaign/machine/REPORT.md)

### rob-all-models Every model in the gate: TAKEN

- **What it is.** The model tests run on every model that builds whenever a model or what compiles it changes.
- **Reasoning.** The default build has four models, and a user has fifty. Quarles names wrong partials as a main cause of non-convergence in SPICE, and they cost a second to find.
- **Measured.** Of 55 kinds, 49 are right on 256 points each; `mos2`, `mos3`, `mos9`, `mesa`, `hfet2` and `l_utsoi` are not.
- **What would improve or reopen it.** Default cards hide effects: `mos1` and `mos6` have the fault of `mos2` and pass.
- **Evidence.** [15 robustness](../15-robustness.md).

### rob-card-defaults What a card leaves out, filled in as ngspice does: TAKEN

- **What it is.** 16 cards that leave out what users leave out, or hold a value past the textbook's range that ngspice takes. One device a bias, every terminal on its own source; its currents at rest and at 1 MHz against ngspice's C models.
- **Reasoning.** A wrong default is silent: the run completes, and only a reference shows it. The coverage table found four; the fixture made to hold them found four more at once (a pnp's side, its substrate diode, VBIC's pnp, level 6's squares).
- **What it assumed.** That ngspice is right. Its release is not for a bipolar's area, and its level 6 resistance follows from an order of two loops; the first is judged by the head, the second is copied, since users' cards were fitted with it.
- **Lesson.** At rest a default of a resistance shows, at 1 MHz one of a charge: 24 biases and two frequencies cost 0.2 s.
- **What would improve or reopen it.** The other forty files. A model joins with one line in `tests/fixtures/ngspice_defaults.py` where ngspice has it.
- **Evidence.** [DECISIONS M13](../../DECISIONS.md); `tests/model_defaults.zig`.
