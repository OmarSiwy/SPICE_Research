# For the cleanup: `src/solver` but `integrate`, and `src/operating_point`

By reading, by searching for callers in `src`, `tests`, `tools`, `bench`, `research` and `build`, and by asking the planner, 25 December 2026, on `main` f48cf572. **No line was taken out; lines are estimates**, code lines without comments and tests, of 15,981 here. `solver/integrate` is in [run.md](run.md). Not read whole: `minimum_degree`, `pivot`, `lane_order`, `independent_sets`, the inside of `nested_dissection` and `torn_krylov`, `dense_eigen`.

## 1. Who gets what

The planner's choice on the decks of `coverage/decks` that a driver with BSIM4 and the linear models can run, 89 of 159 (the others need a model it lacks, or took over two minutes):

| Choice | Decks |
|---|---|
| general exact factor; held factor; **torn solver** | 65; 21; **2, one mesh and the same mesh shuffled** |
| minimum degree; independent sets; **nested dissection** | 56; 32; **0** |
| replay; **an inverted solve form** | 88; **0** |
| start in wave order | 12, operating points and sweeps |
| **an estimator** | **0** |

Two of these are large, so they were timed with a pin against them, one worker, ALONE, others 5 and 6% of a core, medians of 7, 5 and 3:

| Operating point | As planned | The other way |
|---|---|---|
| `op_mesh_1k` | torn 10.4 ms | general 9.7 |
| `mesh_600` | torn 5.2 | general 4.4 |
| `postlayout_bsim4_mesh_dc` | torn 9.9 | general 9.0 |
| `postlayout_thick_dc`, 73,731 unknowns, the bench's own square-law device | torn 443 | general 627 |
| `digital_pll` | minimum degree 1,856 | dissection 1,883 |
| `caravel_clocking` | minimum degree 1,244 | dissection 1,249 |
| `sense_amp_column` | minimum degree 30.6 | dissection 34.4 |

The torn solver was admitted on 20 December at 60 Newton iterations a point (BENCH 16). Since the torn *start* (ST1) such a point takes 2, and building the solver costs more than the factors it saves. The dissection's best cases were transients that the held factor serves now (HF11).

## 2. What can go

*Nothing is lost by these: 120 lines.*

| What | Where | Lines | What shows that it is safe |
|---|---|---|---|
| The lists of steps by level, and `depth` | `sparse_lu/symbolic.zig` | 26 | no reader but its own tests, since the walk goes in order (K12); made anew at each pivoted factor |
| A nodeset's `Holds` beside the `.ic`'s `Anchor` | `nonlinear/homotopy.zig`, `operating_point/root.zig` | 20 | both add `s` to a diagonal and `s (x - v)` to its row; one ends after its rung, the other stays |
| Three union-finds | `supplies.zig`, `adrift.zig`, `core/classes.zig` | 18 | the same body; the third goes with the torn solver |
| `Layout.apply` | `held/sweeps.zig` | 17 | the tests' oracle alone: into the tests |
| `Numeric.growth` of `direct`, `Reduction.columnOf`, `entryCount` | `direct.zig`, `reduction.zig` | 14 | tests alone |
| `Key.epoch` and `Key.block` | `cache.zig` | 12 | 0 and 0 at the one call |
| `exactProduct` | `sparse_lu/front.zig` | 7 | a hook that fails with `NotBuilt`; its known gap goes too |
| `newton.Options.scale`; the number type of `gcr.Space` | `newton.zig`, `gcr.zig` | 9 | 1 and `f32` at every call |

*These take rows of docs/OPTIMIZATIONS.md with them, so they need the owner's word: 3,640 lines.*

| What | Lines | What shows it, and what is lost |
|---|---|---|
| **Nested dissection**: its folder (1,488), `plan/ordering.zig`, its admission, `put_off` | 1,600 | nobody gets it; five rows. Lost: a thick transient that the held factor refuses (a source `H` in it) has no second order. That case was not timed |
| **The torn solver N2**: its folder (669), the trial and `mesh_may_tear` in `run`, `meshBlocks`, `Preconditioner` | 900 | it loses on three of its four circuits; six rows. Lost: 627 for 443 ms on a thick array of a cheap device. Won: a session with a mesh leaves its fixed nodes out like any other. `gmres.zig` stays, `periodic` calls it |
| **The inverted solve forms**: `schedule.zig` (324), `solve_forms.zig` but for `solveReplay`, `Applied` and `Inverse` | 600 | a pin alone; slower on this host; two rows. The planner's side (162) is in run.md |
| **Dense LU as a member** | 250 | a pin alone. `solveDense` stays: `waves`, `undecided` and `shooting` call it, and it can be the tests' oracle too |
| **The chord on a nominal factor**: `chord`, `solveOnNominal`, `solveShared`, `solveReplay` | 160 | a pin alone, two rows. Lost: `prelayout_bsim4_sweep` 450 to 22.8 ms, 20 December, the bench's largest single gain here; so the question is whether a deck's Monte Carlo should get it, not only whether it can go |
| `sparse_lu/relax.zig` | 130 | dead: its own test and a program of `research` |

## 3. The traps

- **`count == 1` as a literal** in `sparse_lu/root.zig` (0.68 of a solve) and **`enterLanes(1, ...)`** in `held/taken.zig`: the same call twice on purpose, so that one lane's loops are plain copies.
- **`subtractMasked`** in `tile.zig`: a plain store beside a mask, 0.75 on `digital_pll`.
- **`lane_batch.zig` is there for equal bits first** (SO7): a lane of a batch must have the order and the arithmetic of its run alone.
- **`taken.zig`:** which node leaves and in what order are two questions, and one walk for both refuses coupled coils. The check for `none` beside `known` is two sources from one node to ground. Without the bound on shares, differential stages double them each time. The matrix copied an entry at a time cost 1.08 of a run on four workers, shared among the workers no less.
- **`unseen` in `held/nodes.zig`, the pivot test at 1e-6 (HF15) and `strained.zig`** are there for right answers. So is `refuseUnbalanced`, which puts the limiter's points back after its second look.
- **`Leaning`, `tired`, `renew`** in `held/shelf.zig` look like three rules for one thing. Leaning alone saves 43% of the factors, a solve's own matrix 0.85 of a run with long steps (HF4, HF14).
- **`resume.zig`** is seen by one test that counts resumed fallbacks and by no answer.
- **`postorderSteps` is left out for independent sets**: their order is the lanes'.
- **`Supplies.release` works from a list, `tie` does not:** see below.
- **A node whose volts are amperes** needs the siemens at which a volt's test is an ampere's (HF17): 1 S for 1 uS took 486 iterations for 306.

## 4. Met on the way

- `crewSize` in `held/root.zig` prices a direction at 1.4 ns an entry, and HF9 has measured 0.33 since. How many workers a held solve gets hangs on it.
- `Supplies.tie` goes over all sources once for each link of the longest chain of them. A chain listed backwards is quadratic, as the order in `taken.zig` was: 4.1 s for 25,000 sources, unoptimized, before it was mended. By reading, not timed.

## 5. Architecture: three proposals

1. **A current leaves the matrix in one place.** Today there are three: `direct.tied` for a linear circuit (AS2), `held.Numeric.space` for the held factor (HF13, HF17), and for the exact factor beside transistors no leaving at all but a pair in the pivot sequence (SO13, `pairs.zig`, 148 lines). The third was kept because leaving gave the same 1.16 and failed beside a controlled source, 2.26; its record names what would reopen it, "a form that takes a source out whatever else is in the circuit". HF17 is that form, and its copy costs 1 to 3% now.
   *Small step:* time the ammeters' decks with it, from branch `taken-out` (66835642). *Whole step:* `Taken` in `direct` for both members, 190 lines less. *It moves* the bytes of every circuit with a source between two nodes. Beside a source `H`, which is refused, the ammeters would cost 2.27 again.
2. **One exact factor behind one door.** With the torn solver, dense LU and the inverted forms gone, a member is exact or held. `direct.zig`, `exact.zig` and `thin.zig` (327 lines) then say "general or in lanes, and is it held" three times over; as one file some 100 lines go, and with them the four-way switches for `singular`, `smallPivot` and `totals`. *It moves* no byte.
3. **One graph of the circuit for its start.** `supplies.zig`, `adrift.zig` and `meshBlocks` each walk sources and resistors to ask what hangs together by what. One component list, made once: 40 lines, and `tie` loses its passes. *It moves* nothing if the order of ties is kept.

**Files with two owners:** `operating_point/root.zig` holds the batch, the iteration, the judging of a point and the start in waves; `held/root.zig` the member and the way its currents leave; `sparse_lu/root.zig` the batch of lanes and every solve (470 lines, 1,000 more of tests).

**The order to read in:** `linear/system`, `direct`, `reduction`; `sparse_lu/symbolic`, `pivot`, `replay`, `root`, then `tile` and `front`; `lane_order`, `lanes`, `thin`; `held/branches`, `nodes`, `shelf`, `gcr`, `root`, then `slices` and `taken`; `nonlinear/newton`, `continuation`; `operating_point/root`, `supplies`, `waves`, `late`.

## 6. The sum

| | Lines |
|---|---|
| Nothing lost | 120 |
| With the owner's word: some seventeen rows of the register | 3,640 |
| The three proposals beyond that | 330 |
| **All** | **4,090** of 15,981, some 400 of them in `run`, `plan` and `core` |
