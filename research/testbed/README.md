# The testbed: one program in which every idea is a switch

With every switch off it is ngspice 47 (45.2 until 23 December 2026, DECISIONS SC13): the same accepted steps, rejected steps and Newton iterations on every transient case and sweep, and on every operating point where ngspice agrees with itself. An idea is one file. The runner tries it on the cases, compares it with ngspice **at equal error**, and says whether its kill line held.

```sh
model/build.sh                          # once: the transistor (VerA's BSIM4 and its straight-line kernels)
python3 cases.py                        # once: decks, ngspice's answers, fine references
python3 -I layouts.py                   # once: the matrices
python3 run.py --baseline               # every switch off against ngspice; must say `equal`
python3 run.py r5t-R1 r5w-W             # a batch: each idea alone, fast cases
python3 run.py --full r5t-R1            # a verdict: full cases
python3 run.py --together r5t-R1 r5w-W --leave-out
python3 bound.py steps                  # the most any idea on a term could save
```

Data live in `/home/claude/work/testbed-data` or where `$TESTBED_DATA` says, with their hashes in `cases.json`. The C++ builds by itself, **into that folder** (`build/`).

On our own machine there are two folders for now, and `cases.json` and this checkout's steps belong to the second:

| Folder | ngspice's answers | For |
|---|---|---|
| `testbed-data` | 45.2 | lines begun on 45.2's steps, from a checkout older than SC13; also every campaign's own circuits and the layouts |
| `testbed-data-47` | 47 | everything new; the 41 cases of `cases.json` |

```sh
export TESTBED_DATA=/home/claude/work/testbed-data-47
python3 cases.py check                  # must say `41 cases as recorded`; on the other folder it lists what differs
```

Never run this checkout on `testbed-data` while a line of 45.2 is open there: it would build its own steps over that line's program. Fine references (`.fine`) serve both, since a step of zero has no last two steps before a corner.

## Adding an idea

1. Bound it first: `python3 bound.py <term>`. Under 3% everywhere closes it.
2. Copy the nearest file of `ideas/` to `ideas/<ledger id>.cpp`. Fill the header **before the first run**: `idea`, `name`, `changes`, `class` (bitwise, tolerance or approximate; a bitwise idea that changes one bit is killed), `bench` (tran, op, dc, matrix), `hooks`, `term` (the count it should lower), `kill` in words, and `kill-if` as an expression that is true when the idea is dead. Optional: `options`, `record`.
3. Write `IDEA(tag, "<ledger id>") { ... }`. Read `engine/run.hpp`: it holds every hook and all that a hook sees. `replace` puts a function in ngspice's place (one idea a hook); `wrap` adds to whatever is there.
4. Evaluate, factor, solve and multiply through `Run`'s primitives: they count. Arithmetic of your own must add to `run.count`. Numbers of your own go to `run.count.notes`.
5. A linear solver, an ordering or a preconditioner is a `LinearSolver` (`engine/linear.hpp`) given to `run.install_solver`. The same file then runs in the matrix bench and in the transient; `ideas/r5-S1.cpp` is the example.

| Changes | Hook |
|---|---|
| Step length, order, acceptance of a step | `propose`, `judge`, `bound` |
| The integrator, with stages | `formula` (and `Step::stages`) |
| Start of a step; of an operating point; of a sweep point | `predict`; `start`; `sweep_predict` |
| Which devices are evaluated, and how | `evaluate` |
| The matrix | `assemble` |
| When Newton stops | `accept` |
| Several steps at once, their order | `window`, `next_clock`, `regrid` |
| Anything else in time | `transient`: the whole loop, on the same primitives |

`kill-if` may use, for a case or a group: `saving(where, term)` (ngspice's count over the idea's, at the defaults), `at_equal_error(where, term)`, `least_saving`, `least_at_equal_error` (the worst case instead of the geometric mean), `error_ratio(where)`, `same_counts(where, ...)`, `same_bits(where, ...)`, `iterations(case)`, `note(case, name)`. Terms are the counts of `engine/counts.hpp`, `time_1`, `time_4`, `time_16`, `time_64`, `time_card`, and in the matrix bench `us_factor`, `us_solve`, `us_factor_solve`.

## Counting on GitHub's runners

The machine at home is one physical core. Counts do not care where they are made, so make them there: 4 cores a job, every command its own job, no limit on minutes.

```sh
R=/home/claude/work/build/remote.sh
$R start <branch> <name> 'python3 run.py --full r5w-W' 'python3 bound.py steps'
$R show <name>              # each job, and what its command printed
$R get  <name> <folder>     # the records it wrote (runs/*.json and other files under research/)
```

- It pushes the branch's **last commit**, with its history, to the owner's **public** repository. Commit first; publish nothing that is not ours.
- Commands run in `research/testbed`. Data, ngspice and the transistor are built from public sources (`remote/setup.sh`) and cached; `remote/check.py` compares them with `cases.json` and `matrices.json`. A branch with cases of its own makes the missing ones by itself; commit its `cases.json`.
- **Counts only.** `timed.sh` and `--timed` refuse there, and the matrix bench's microseconds mean nothing.
- Both sides use the same generated transistor (research/testbed/model/public.sh: VerA at Scouren/VerA 591672b0 with its straight-line kernels). On the other scales of a sweep a busy case can then take a slightly different grid (`logic_1k`: 645 steps here, 628 there, at 0.35), and `ring_*` and `op_mesh_*` from a cold start, and the matrices of `mesh_1k_shuffled`, take another path: compare those within one machine.

## Reading the table

Two lines a case: ngspice's counts, then the idea's at the same tolerances. `error` is the idea's error over ngspice's, against ngspice at its most accurate, taken to a step of zero (`fine.py`): the larger of the worst node and time and of the root mean square. The savings after it are **at equal error**: the tolerances are swept over twelve scales, six with `--full` (the longest step moves with their root), and the work is read where the error is what ngspice reaches at its defaults, for both norms; the smaller saving counts. Errors within 5% of each other are compared where they are. `(at least)`: even the loosest scale was more accurate.

## Added error: the class of an idea

Every transient run of `run.py` ends with a class (CAMPAIGN.md, "Accuracy"), read at the default tolerances:

- **grid kept** (the idea leaves the hooks of the step rule alone, and accepts and rejects as many steps as ngspice; its points may shift, because the truncation test reads its charges): the program solves the idea's own accepted grid again, every device evaluated, Newton to 1e-9 V or below (`added=1`, `engine/converged.cpp`). `added error` is the distance to that solution, worst node and time and rms. Its limit is the larger of ngspice's own distance on its grid and 1% of ngspice's total error; the last column is the share of the limit used.
- **grid moved**: the total against the fine run, read at the fine run's times, over ngspice's; 0.5% is the resolution. An idea with a step rule, an integrator or a time loop of its own is judged here too.

An idea is as good as its worst case, and has no class until the groups `gain` and `attack` ran: they are part of every run without `--only`. `kill-if` may use `accuracy("group")`: over 1 is over the limit. Checked: with ngspice's Newton tolerance cut by 10, 100 and 1,000 the added error of `opamp_open` falls from 1.0e-5 to 7e-7, 1.5e-7 and 5e-8 V, that of `logic_100` from 8.3e-4 to 5e-7 V.

Passing ngspice's own test is no proof of accuracy, and solving its steps better does not always lower the total: judge by this.

**An idea that moves the time grid is judged by `../campaign/steps/sweep.py` as well.** The error above is read at the points a run publishes, so a rule that publishes no point where the answer is hard looks better than it is. `sweep.py <case> <idea> [name=value] / <idea> ...` reads every run at each time of the fine run too, along the lines between its points, which is what `wrdata` gives a user, and prints the whole curve of work against error, so that one lucky grid shows. **The saving to quote is the least over the worst node and time and the root mean square, on both readings, and on every case**: one case that ends above ngspice's error puts the idea in the class `worse` (CAMPAIGN.md). The third reading it prints, along a monotone cubic, is for information: at tight tolerances it is up to nine times further from the fine run than the lines are, so it measures the cubic.

`clock=1` prints the seconds spent evaluating, factoring and solving, `threads=<n>` spreads the evaluation over cores, `klu=1` takes ngspice's solver in place of the testbed's: for timed runs of the program itself.

**Times are modelled**, from the log of every round and the prices in `prices.json`, each with its source. They leave out set-up. `--timed` measures this program on one core; `--timed` takes the lock itself. The matrix bench always measures: its times count only when the whole command ran under `/home/claude/work/build/timed.sh`. Never put `--timed` under it: it would wait for itself.

## What it cannot say

(Settled 2026-12-22: ngspice's odd refusals on repeated short pulses. A source there asks for its next corner only when it lands on the one before; where a period begins, a rounding can make it ask for the present time, the request is ignored, and the next step runs into an edge it does not know. The testbed now does the same arithmetic, down to how ngspice reads a number: `next_known_corner` in `engine/baseline.cpp`, `ngspice_number` in `engine/circuit.cpp`. All transients agree in steps, refusals and iterations, `campaign/steps/own_snaps.py`'s ten among them. An idea that replaces `propose` does not have this quirk.)

- Models other than BSIM4, inductors, floating sources, events and digital blocks.
- Anything about threads, cache lines or a card that is not a price in `prices.json`: those need the machine.
- An error smaller than the fine run's own (`share_open` in cases.json).
- `sram_10k` and `tran_post_2k` against the truth on this machine: their fine tables were made on a runner and are too large to bring back. Judge both with `remote.sh`; here the program leaves their error out. The old 1 ps tables are kept as `.fine1ps`.
- A saving in Newton iterations from a cold start on `ring_*` and `op_mesh_*` below about 3x: ngspice's own count moves that much with the order of the nodes (`spread` in `cases.json`; `--baseline` prints `chaotic`).
- One price a product: a solver that makes a product cheaper (lanes, blocks) shows it only in the matrix bench, where it is timed. The testbed's own LU refuses factors of over 3e8 products (`mgmt_protect`, `RAM128`): an idea for those brings its own.
- The layouts have real wires and synthetic device values.
