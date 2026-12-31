# What is being built

## The second round, from 29 December 2026

The owner, 29 December, on the FinFETs: "If it is within this simulator do it." All three parts are: `src/device/`, a row of the machine file, five words in `build/shapes.zig`; VerA stays as it is. And: "fix .pz to find them all, so research and go."

| Package, branch | Its files | In this order | Done when |
|---|---|---|---|
| **`build-finfet`** | `src/device/assembly/{kept_shape,replay}.zig`, `bench/bottleneck/machine.zon`, `build/shapes.zig` | 1. `cmg-replay` (`research/tran/finfet-replay.patch`) 2. `cmg-width` 3. `cmg-units` (`finfet-units.patch`) | the paper's chains with `fold=0` at most 0.35 of today's time on one core; no added error over its limit |
| **`build-replay`** | `src/text/control/spectra.zig`, the reader's columns, replay's test behind `build-finfet`'s part 1 | 1. `kept-cards` 2. `four-bend` 3. `ground-row` with `wake-floor`, once part 1 of `build-finfet` is on `main` | `.four` at 100,000 devices under 200 MB; `.tran` with replay at most 0.90 of today's instructions on the mean of nine kinds |
| **`build-balance`** | `src/analysis/periodic/`, `src/solver/steady/spectral.zig` | 1. `hb-once` 2. `hb-order` 3. `hb-known` | `hb_amplifier_100000` with `fold=0` 4.50 to at most 3.2 s on one core (corrected 29 December: first written as "100,000 unlike devices", but the 4.50 were of this deck, whose transistors are equal); the unlike twin is told beside it |
| **`pz-all`** | `src/analysis/pz.zig`, `src/solver/linear/eigen/{pencil,dense_eigen,sparse_eigen,deflation}.zig` | research, its lines, then the code: every pole and zero of a circuit past 200 unknowns, where 40 are given today | every root of circuits with closed forms to the tolerance of today's, none lost and none too many; the size up to which all are given stands by its cost |
| **`layout-threads`** | none until its bounds are in | research: where the threads of a large layout's transient go; then what is worth building | a table of the run by region at 1, 2, 4, 8 and 16 threads, the bound of each cure, and the best one built |

**Where it stands, 29 December 2026, 13:30, with batch-125.** Clocks: `vs-driver` or the command, main against the batch in turns, one of the owner's other projects beside it on one to two cores, so each is DISTURBED and tells the size of a gain, not its second digit.

| Package | In batch-125 | By the clock | Left |
|---|---|---|---|
| `build-finfet` | `cmg-replay` (RB11), `cmg-width` | 4,000 FinFETs 1.71 to 0.54 s on one core, 0.35 to 0.19 on eight; 1,000 0.43 to 0.16 | `cmg-units` |
| `build-balance`, ended | all three (P22 to P24); the check's guess in another form than researched, for the first hid what it judges | alone on the machine: `hb_amplifier_100000`, `fold=0`, 4.46 to **3.10 s** on one core (3.2 asked), 3.10 to 1.83 on eight; the unlike twin 5.12 to 3.53 and 3.39 to 2.15 | nothing; on the way: eight threads bring nothing over four, for the plan wakes four; a period that does not last is told by nobody (ISSUES.md) |
| `build-replay` | `kept-cards` (KM10); `four-bend` is dropped: 30 circuits nobody had seen, three lines of four missed | memory: `.four` at 100,000 devices 1,087 to 57 MB, 1,611 to 137 with `fold=0` | `ground-row` with `wake-floor` |
| `layout-threads` | `own-vectors` (HF18) | `layout_rw` on eight 126 to 110 s, where the counts foretold some 77 | where the time stays; `own-kept`; `own-tree` waits for the owner |
| `pz-all` | nothing yet | | the windows in Zig |

**Batch-126 is on `main` (d2595eaf, 29 December, 19:05):** `cmg-units`; `own-kept` and the rows sorted inside 1,024: `layout_rw` on eight threads 112 to 100 s, one foreign core beside both; `layout-threads` has ended. The run waits for memory (33.5 GB/s on eight cores, 24.7 on one), so what comes next on layouts is `tran-bytes`, or `own-tree` by the owner's word. For batch-127: `pz-all`, `quick-start`, `hb-lasting`.

**Where the second round ends, 30 December 2026, 01:30.** On `main` since: `pz-all` (PZ1: every pole and zero, counted by the determinant); `quick-start` (ST15: 0.54 of the paper's FinFET chain, the same bits wherever something is fed back through a gate; the owner's yes beside two patents, chapter 14); with batch-129 `hb-lasting` (P25: a period that solves its equations and that no circuit keeps is told) and `cell-starts` part 1 (C22: 6,384 of 6,384 cells of ten FinFET decks stand where their nodesets say, 20 before). With batch-130 its part 2 (ST16): FinFET logic whose flip-flops the deck names starts in 0.02 to 0.05 of the operating point; designs whose loops nobody names keep today's way, bits and time.
The day in one table, this machine, `fold=0`: 4,000 FinFETs 1.71 to 0.22 s on one core; `layout_rw` 126 to 100 s on eight threads; `hb_amplifier_100000` 4.46 to 3.10 s; `.four` at 100,000 devices 1,611 to 137 MB.

**Open, in the order I would take it:**
1. The final measurement with one program and the paper's tables ("Behind them", below): the numbers of `research/final` are of before this round. It needs a quiet machine for some three hours.
2. `tran-bytes`: a large layout waits for memory (33.5 GB/s on eight cores, 24.7 on one); evaluation, assembly and step control read 0.73 of its 1.7 TB (counted on two L3 groups; some 1.25 TB on all four). Built on 30 December as RB13 and GA5: 1,251 to 1,131 GB at eight workers, main's bytes; the clock waits for the quiet measurement and has to resolve 3%.
3. A balance wakes four workers at most, and eight bring it nothing (`hb-owner`). Growth in many parts of which no two are alike is not told (ISSUES.md).
**Decided by the owner, 30 December:** `ground-row` for BSIM4 alone goes in (RB12), and the longer sizing search (KR21); `small-flat` is held off; `own-tree` is not built. The final measurement and then `tran-bytes` are next; the measurement's graphs go into README.md.
**The order since 30 December, 15:45** (the owner: the paper was a way of keeping us on track and may be deleted; "step 7 now, and step 6 before step 5"): side by side `card-more` (FinFETs, the host's part), `card-choice` (the choice, `.mc` and `.step`) and `tran-bytes`; then `src-layers`, with which the paper's outline and the branch `paper` have gone (`results.md` and `numbers.tsv` stand in `research/final/`, with those who read them); then the measurement on a quiet machine, for README's graphs alone; the other compiler whenever its files come. The numbers below are of the morning.

**Where it stood on 30 December, 22:10.** On main: FinFETs and folding on a card, models without an image evaluated beside it, `tran-bytes`, the choice of card or processor (`circuit-core calibrate` once), and the runs of a `.mc` or `.step` side by side on a card where one is asked for. Running: `card-guard` (a run whose price proves wrong leaves the card, by counts), `abi-14` (models of another compiler beside VerA's, by `docs/MODEL_COMPILER.md`), `src-layers`.
Kept for the H100: `clocks.py runs` (at most 0.75 of one at a time with eight at once, or the runs side by side go out again), `circuit-core calibrate` and a circuit on a resistive rail there, for the 8 us an entry of a long row were measured on an RTX 3070 alone.
Later, each a task of its own: a processor that goes on from a card's last published point (today it begins from nothing); a kernel that cuts a long row over a card's threads; the images for SkyWater and PSP103 (`card-inner`: 31 s of one core once, 3.4 MB in every program).

**Where it stands on 31 December, 02:20** (main d37882d1). Done and on main: all of the card's list but SkyWater and PSP103 on it, `card-guard` with it; `src/` in six folders (LY1), the solver in nine modules and the reader in three (LY2); `tran-bytes`; version 14 of the model interface, with `-Dcore-models=<folder>` for models that come as LLVM's text.
Running: `abi-14` judges 61 models and 50 kernels of another compiler beside VerA's (`research/abi-14/differences.md`). Whole runs, eleventh set, one worker, time on a shared machine: c6288 0.81 of VerA's, 4,000 FinFETs 0.89, logic 0.91 to 0.96, memory 0.93, the same steps. The rule for a switch of the default: a kernel at most 1.02 of VerA's cycles; a whole model too, or up to 1.2 where every card of the corpus meets a kernel.
With the owner: how the texts reach a build. An archive that a build fetches by its hash (4.7 MB for the default models, 31 MB for all, no tool needed beside Zig), or the compiler built from source beside it. The lead is for the archive.
**31 December, 11:30** (main 70c7a3e0): VerA in C++ makes every model in the build, an input of `flake.nix` by commit (ML18), the older one and the layer over it are gone (ML19), and so are four FinFET kernels that nothing met (ML20). Of the line below only the measurement and README's graphs are left.
A new VerA comes in so: its commit into `flake.nix`, its texts beside the last judged ones, then the suites with every model and the card in view, the decks' bytes and the ledger. Still open on its side: a build without the LLVM library, and a cheaper `admit`; 723 cards that no kernel serves wait there for shapes.
Then, in this order: the switch; the 17 images for a card from the same texts; `$static` for the two PSP models with a delayed channel; VerA and `src/device/vera/`'s generating half out, with `FATAL_BY_VARIABLE` in `bsim4va.va` and its lookup in `card.zig`; the measurement on a quiet machine, with the clock of `tran-bytes` (commit dc8d92ba against 25de7613, both to be built anew for it, 3% to be resolved) and of all kernels in it; README's graphs.

**Asked by the owner on 30 December, once the measurement (main d73698ca, begun 08:41, stopped at 13:08 with ten headlines done) has ended:**
1. The measurement's numbers into `research/final` and the paper, and graphs of them into README.md: ngspice, Xyce and VACASK; a row that folds stands beside itself with `fold=0`.
2. The estimates that the command prints against the times that runs took (`research/forecast/told.py`); prices mended where they miss, and judged on circuits that did not mend them.
3. No model named in the core. What it asks by name today becomes a property where a model is registered: who may sleep and who has no budget at ground (`kept_shape.zig`), the gate's shortcut, what is remembered beside a charge and who has no charge (`batch.zig`), the charges that the step is tested by (`step_charges.zig`), whose multiplier is no copies (`folded.zig`). The same bytes; `check_style.py` then refuses a model's name in the core.
4. The owner, 30 December, on the card's two limits and on the names: "We need to fix this, and also fix the hardcoded device models and paths". `one-path` is on `main` (91fa52b3, 30 December, 13:48) and has ended; `card-more` goes on. Two packages: **`one-path`** (point 3, then one way for each analysis at every size: `.pz` always by the blocks of its pencil; what else changes its method by size) and **`card-more`** (a card takes every model that has a kernel, FinFETs first; folded circuits; then `.mc` and `.step` of `.tran` as lanes of the card, the only analyses beside it that a card gains on). The owner, later the same morning: card or processor is chosen by the program itself, by the hardware that is there, and the user is told how long it takes; `evaluate=` stays as a pin.
5. `tran-bytes`.
6. A card against the processor with one program, large layouts first: the RTX 3070 here; an H100 once the owner has opened Modal and named the most it may cost.
7. **`src-layers`** (the owner, 30 December, on the tree below: "Agreed, this is good. Do it after they are merged"): begun when `one-path` and `card-more` are on `main`, and by one hand alone, for every open branch would break.

```
src/
  text/       reader (lines, expressions, numbers), netlist (cards and models to a circuit), control (sweeps, searches, measurements), output
  session/    run, sched, plan, forecast, calibrate, advise
  analysis/   a file an analysis; shared: operating_point, small_signal, periodic, window
  device/     model, vera, kernel, assembly, technique
  solver/     linear, nonlinear, integrate, steady
  base/       core, exec, probe, events
```
A folder imports from those below it alone; `build/modules.zon` says so already, module by module, and stays the judge. The bench's own code goes from `bench/bottleneck` to `bench/`.
*First, files moved and nothing else:* `git mv`, the paths of `modules.zon`, some 3,000 mentions of `src/<folder>/` in the documents by a script (`check.py` finds what it missed). The same bytes of every answer, the ledger at 0.00%, no line of logic changed.
*Then the two large ones cut into modules,* each with tests of its own: `solver` (31,500 lines, `linear` alone 25,000: `sparse_lu`, `held`, `torn_krylov`, the eigenvalue searches, `nonlinear`, `integrate`, `steady`) and `frontend` (16,000 lines in one folder of 50 files). In the way stands one circle, `sparse_lu` imports `held` three times and `held` `sparse_lu` twice; its cause is found and cut, no shared folder made for it.
*Moved* on 30 December, by `tools/layers.py` (LY1); the script went on 31 December, with the last open branch over (it stands in 7100f3eb). The cut into modules is `src-modules` (LY2): the solver nine, the reader three, the circle gone.
*What it is for:* a reader finds a file by asking what it stands on; a module is tested by itself; and if Zig compiles modules side by side one day, the two largest are ready. It makes no build faster today.
8. **Another Verilog-A compiler in VerA's place** (the owner, 30 December). Its contract is `docs/MODEL_COMPILER.md` with `docs/model_abi.h`: LLVM IR as text, compiled by the LLVM inside Zig, the ABI at version 14. None of the 59 models fixes its structure by a parameter. When its first file stands: version 14 into `src/device/vera/abi.zig` beside 13, linked model by model, judged by the table at the contract's end. When the kernels are through, VerA goes, and the layer that maps it with it (the owner: "you can remove your VerA translation layer"): `src/device/vera/{card,evaluate,kernel,shape,tables,window,root}.zig`, 1,560 lines, its row in `build.zig.zon`, its runs in `build/models.zig`; what stays is the ABI, under a name of its own and beside `device/`. No shim is left for it.
**Still with the owner:** `hb-march` and `hb-grow` beside their patents; the old folder names in the history.

**Added on the way:** `hb-lasting` (a period that solves the equations and does not last is told, for `.hb` and `.pss`; found by `build-balance`), and `quick-start` (the owner, 29 December, on the operating point of FinFET chains: "Yes, lets try it"): why plain Newton gives up there, a shorter ladder, and only then sleeping at rest; the same state on every circuit, the paper's chain at most 0.75 of its instructions.
**Ended:** `build-finfet`, all three parts, 0.27 of the time on the paper's chains where 0.35 was asked; `build-replay`, `kept-cards` alone: `four-bend`, `wake-floor` and `ground-row` each missed a line on circuits nobody had seen; `build-balance`.

`hb-grow`, more of `hb-march`, `ce-certify` and `small-flat` are in none of them: they wait for the owner's word.

## The first round: ten improvements in five packages

The owner, 28 December 2026, 13:30, on the table "Paths to the next speed" (`docs/research/INDEX.md`): "Yes, I would suggest planning out the implementation so we can just pump them out rather than implement 1 by one."
The packages are cut by the files they touch, so all five are built at the same time. Within a package the order is fixed. A row is done when it stands on `main`.

| Package, branch | Its files | In this order | Done when |
|---|---|---|---|
| **`build-periodic`** | `src/analysis/periodic/`, `src/solver/steady/spectral.zig`, `src/analysis/{hb,pss,pac,pnoise,hbac,hbnoise}.zig` | 1. `lin-hb-tables` (`research/balance/a-lanes.patch`) 2. `cA08-mf`, driven circuits and oscillators (`e-free.patch`) 3. `hb-march` (`d-march.patch`) 4. `pac-space`, `hb-crew` | 1: every answer's bytes, `.hb` at most 0.55, small signals 0.4 of the instructions 2: the same orbit, `.pss` at 449 and 845 unknowns under 0.1 3: no deck that has an answer loses it |
| **`build-small`** | `src/analysis/{sens,noise}.zig`, `src/session/run/memory.zig`, `src/text/reader/{builtin,number}.zig`, `tools/`, `research/final/final.py`; then a file of its own for the flat list | 1. `sens-rows` (`research/small/sens-rows.patch`) 2. `small-start` (`start.patch`) with `bare-clock` 3. `noise-singles`: a single source where the deck names it or asks for all 4. `small-flat`, under 32 unknowns, behind `unlike-transistors` | 1, 2: the same bytes 3: spectra and totals the same bits, a named source given 4: the same bytes, large circuits within 0.5% |
| **`build-reduced`** | `src/analysis/operating_point/late.zig` and one new file beside it; one new file for the fold and its call; ten lines in `src/device/assembly/step_charges.zig` | 1. `rep-start`: a layout's operating point begun without its wires; red test: `n446` of `digital_pll` at 0.56293 V in every order of the elements 2. `rep-fold`: equal parts folded before the run; its red test: a latch keeps its two halves | 1: the same point in six orders, 1.8 to 2.6 times on two layouts 2: exact against the whole circuit's careful run; nothing folded, nothing changed |
| **`build-runs`** | `src/text/control/runs.zig`, `template.zig`, the session that takes new cards | 1. the price that `run-beside` leans on: a point with all its slopes, measured 2. `run-beside` for `.mc`, `.step`, corners 3. the slopes of a search | 1: under 2.2 runs, or the search's part is dropped 2: a run hangs on the nominal one alone; the same bytes at 1, 4 and 16 threads; 5 times fewer instructions at rest |
| **`unlike-transistors`** | `src/device/`, `src/base/core/circuit.zig`, `src/device/vera/`, `src/text/netlist/{cards,elaborate,place}.zig` | part 2: transistors of one kernel and unlike cards in one vector | `logic_10k` with every width its own at most 4.4 G instructions, alike circuits their bytes and within 0.5% |

**Where it stands, 29 December 2026, with batch-124:** what each part promised and what came is in `docs/research/INDEX.md`, "Built from these paths".

| Package | On `main` | Left |
|---|---|---|
| `build-periodic` | all, ended | nothing |
| `build-reduced` | all, ended: the start without wires, the fold, the fold of periods | nothing |
| `unlike-transistors` | all, ended | nothing |
| `build-small` | parts 1 to 3 and the passes of a step in fewer instructions (SC25), ended | part 4, `small-flat`: a second path, waits for the owner's word |
| `build-runs` | all: the runs beside the nominal one, cards that keep the words that move, slopes at the frequencies they are read at, sweeps cut along their points, corners that begin at once (KR19), the next run to whoever is free (KR20) | the owner's word on the default end of a sizing search, `itropt=400 relin=1e-4 relout=1e-4` for 20, 1e-3 and 1e-3: with 22 sizes a mean score of 0.418 for 1.594, 1.06, 1.85 and 3.5 times the runs at 5, 12 and 22 sizes (`research/parallel/README.md`, section 9); CMA-ES as a method that a deck names only after two more circuits of 15 to 25 sizes |

The trial beside them, `trial-budget-guess`, ended 29 December: both pieces stay, the first guess for accuracy (`latch` 1.22 times the error without it), replay's budget for time (`pll_settled` 1.13).

**The owner's rule in the code** ("whatever can run in parallel due to independency will run in parallel"): sixteen loops that break it, by gain over lines, `research/parallel/RULE.md`. Each goes to the package that has the file, behind its first parts:

| Rows there | Package |
|---|---|
| 1, 3, 4, 5: `.pss`, `.hb`, `.trannoise`, `.pac` and `.pnoise`, which take as long on eight threads as on one; by the better methods first, then a stretch of the items a worker | `build-periodic` |
| 2, 6, 7, 11, 15: `.dc` over a temperature or a resistor, the first run of many, several analyses of one deck, runs handed out as they finish, searches side by side | `build-runs` |
| 8, 9, 12: the frequencies of `.noise`, `.pz`, the sum over the sources | `build-small` |
| 13: cards prepared on the workers | `unlike-transistors` |
| 14, 16: the factor's structure, a held factor's filling | after these; 280 lines for 1.03 to 1.8 |
| 10: the numbers of a text file | not now: `noise-singles` takes the numbers away |

Each of these shows the same bytes at 1, 3 and 16 threads and at least half of its bound, for the bounds leave out memory; what does not is taken back and its number written beside the loop.

**Between the packages**
- `build-runs` and `small-flat` read the card and the batch as `unlike-transistors` leaves them: both write their first part now and take its merge before the second.
- Nobody but the owner of a file changes it. Who needs a line in another's file asks the lead, who asks the owner.
- **Nobody commits `research/audit/baseline.json`:** all five would. Each sends the lines that moved, by how much and why; the lead renews them at the merge.
- Each part is its own commit range, whole by itself, and is offered as soon as it stands; the lead merges what is ready several at a time, one gate for all.

**What every part brings:** a test seen red first, with its oracle named; its row in `docs/OPTIMIZATIONS.md` with the guard that fails when it is lost; its decision in `docs/DECISIONS.md`; the idea's status in `ideas.tsv` and a dated line in its verdict; its row under "Built from these paths" in `docs/research/INDEX.md` (promised, came, dropped or learnt; `check.py` asks for it), in the same merge; what in it runs in parallel (rule 5 of `AGENTS.md`); nothing of `docs/BLOCKED_OPTIMIZATIONS.md`.

**After these:** `run-lanes`, `hb-fast`, `small-static`; prototypes of `fs-ask`, `search-surface`, `hb-look`, `small-lanes`; and what the list of serial loops over independent work brings (`research/parallel/RULE.md`).

**Speed is judged on parts that are not equal** (28 December, FO1): a circuit of equal parts runs as a few elements, so it says nothing of an engine's work. Whoever makes an analysis faster shows it on the `_unlike` twins of the suite, on logic with a width each, on layouts; for `.hb` and `.pss` too, which fold since 1cc14f34.

**Behind them, the measurement once more, with one program:** no table mixes two of ours. 1. The rows of `research/final` (`final.sh`, runs of milliseconds timed bare). 2. The suite against ngspice, Xyce and VACASK, equal circuits, their unlike twins, the circuits at equal error and the small decks: `spice-work/suite-clock-final/run.sh <our program> <until, ddHHMM>`, some three hours on a quiet machine by its own estimate; the log ends with `EVERYTHING DONE`. 3. `suite.py take` (branch `suite-bench`) fills the table of the four programs and stops where two programs of ours stand in it.

**Which rows fold (FO1), and say so in every table and picture they stand in.** Run by batch-121's program, one thread, times fewer instructions of the whole command than with `.option fold=0`, reading and writing in it; no clock was asked. A number of such a row is the fold's more than the engine's, so `.option fold=0` belongs beside it.
- *Headlines of `research/final`:* `logic_10k_awake` 52 (10,002 elements run as 10), `asap7_4000` 15.6 and `asap7_1000` 4.1 (both as 377: `chain.py cut=125` makes the chain of equal pieces; their `_right` rows are the same circuits). None of `logic_10k`, `drawn_10k`, `drawn_10k_2ns`, `pll`, `pll_settled`, `grid_1m`, `ibmpg6`, `layout_rw`.
- *The coverage table's rows (`all`):* 15 of 159: `logic_10k_awake` 52.6, `sram_10k` 39.6, `finfet_sram` 37.8, `sram_1k` 10.8, `clock_tree` 10.5, `ring_10k` 10.5, `sense_amp_column` 7.9, `crowd` 5.9, `filter_bank_1k.ac` 3.6, `ram2k` 2.8, `pll_1k` 2.6, `sram_100` 2.2, `jge` 1.7, `mcnc_opampal` 1.6, `ring_1k` 1.5.
- *The suite's equal circuits of size, as 9 to 23 elements,* at 100, 1,000, 10,000 and 100,000 devices: `tran_clock_tree` 5.5, 29, 64, 69; `dc_clock_tree` 2.3, 7.0, 10.6, 11.3; and from 1,000 on `four_amplifier` 15, 35, 39; `noise_amplifier` 4.7, 6.0, 6.2; `sp_amplifier` 3.9, 4.9, 5.0; `ac_amplifier` 3.4, 4.0, 4.2; `tf_amplifier` 3.2, 4.0, 4.2. `bench.py`'s `clock_tree` and `amplifier` are the same circuits, not run by themselves here. A curve over size drawn on these shows reading, writing and the fold.
- *Folds since 1cc14f34:* `hb_amplifier`, 29, 71 and 84 times at 1,000, 10,000 and 100,000 devices.
- *Not folded there:* every `_unlike` twin, and `op_power_grid`, `pz_rc_line`, `sens_divider`. So the twins are what measures the engine.
- *The suite's 1,101 other decks:* two, `stress/scaling_parallel_inverters_100` 26 and `_2000` 126.
