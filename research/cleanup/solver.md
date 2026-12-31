# For the cleanup: `src/solver` but `integrate`, and `src/analysis/operating_point`

By reading, by searching for callers in `src`, `tests`, `tools`, `bench`, `research` and `build`, and by asking the planner, 25 December 2026, on `main` f48cf572. **No line was taken out; lines are estimates**, code lines without comments and tests, of 15,981 here. `solver/integrate` is in [run.md](run.md). Not read whole: `minimum_degree`, `pivot`, `lane_order`, `independent_sets`, the inside of `nested_dissection` and `torn_krylov`, `dense_eigen`.

## 0. The torn solver stays

*26 December 2026, by rule 9 of [README.md](README.md).* Section 1 below judged it on the four circuits of ours that had it, and the first number there stood for a removal: "slower on three of four". Its condition, from the code (`run/admission.zig`, `plan/registered.zig`): a session without a transient, a device, a net of resistors on a supply with 64 unknowns or more, and a thick exact factor; so operating points and sweeps of transistors on supply meshes. Circuits drawn inside it by `torn.py`: two nets of about 1 ohm a step, fed every 16 nodes, an inverter at every node between them, 40 in a row, a wire of 200 kohm to the next row; a flat mesh, a cube, a strip of 8.

Instructions of a whole run over those of a program without it (`linear=sparse_lu`, which takes the fixed nodes out as such a program would), one worker, main 01a3f154 with `clean-assembly`. *Planned* is what a user has, *pinned* is the solver without its admission. The answers of all three lie as near to a careful run, some 1e-8 V at most. `torn.py` draws, runs and compares; what it does not draw is a layout of anybody's.

**Sweeps.** Where the planner takes it 0.14 to 0.53 of the instructions, the less the more points:

| Circuit | Unknowns | Drawn | Taken | Planned | Pinned | Cycles, planned (a copy) | Iterations: planned, without, pinned |
|---|---|---|---|---|---|---|---|
| flat 12, BSIM4, 21 points | 434 | 1 | 1 | 0.435 | 0.402 | 0.459 (1.068) | 49, 49, 49 |
| flat 16, BSIM4, 21 points | 770 | 1 | 1 | 0.343 | 0.306 | 0.355 (1.023) | 48, 48, 48 |
| flat 24, BSIM4, 21 points | 1,730 | 1 | 1 | 0.533 | 0.505 | 0.533 (0.970) | 49, 49, 49 |
| flat 32, BSIM4, 21 points | 3,074 | 1 | 1 | 0.488 | 0.464 | 0.446 (1.073) | 49, 49, 49 |
| flat 48, BSIM4, 21 points | 6,914 | 1 | 0 | 1.043 | 0.538 | 1.071 (1.025) | 49, 49, 49 |
| cube 6, BSIM4, 21 points | 650 | 1 | 1 | 0.306 | 0.263 | 0.383 (1.556) | 49, 49, 49 |
| cube 8, BSIM4, 21 points | 1,538 | 1 | 1 | 0.259 | 0.215 | 0.245 (0.947) | 48, 48, 48 |
| cube 10, BSIM4, 21 points | 3,002 | 1 | 1 | 0.239 | 0.217 | 0.249 (0.991) | 48, 48, 48 |
| flat 16, BSIM4, 201 points | 770 | 1 | 1 | 0.263 | 0.252 | 0.324 (1.036) | 452, 452, 452 |
| flat 32, BSIM4, 201 points | 3,074 | 1 | 1 | 0.147 | 0.146 | 0.132 (0.786) | 452, 452, 452 |
| flat 12, MOS1, 21 points | 434 | 3 | 3 | 0.426 | 0.386 | 0.384 (0.926) | 96, 96, 99 |
| flat 16, MOS1, 21 points | 770 | 3 | 3 | 0.330 | 0.292 | 0.363 (0.890) | 98, 98, 98 |
| flat 24, MOS1, 21 points | 1,730 | 3 | 3 | 0.347 | 0.302 | 0.345 (1.011) | 99, 99, 99 |
| cube 6, MOS1, 21 points | 650 | 3 | 3 | 0.287 | 0.238 | 0.314 (0.894) | 94, 94, 94 |
| cube 8, MOS1, 21 points | 1,538 | 3 | 3 | 0.142 | 0.107 | 0.154 (0.997) | 94, 94, 94 |

**Operating points of BSIM4.** Nothing on the smallest, 0.85 to 0.90 on flat meshes of 16 to 32 a side, down to 0.52 on a cube. From 40 a side, and on long strips, the planner refuses it, and the circuit pays for the asking:

| Circuit | Unknowns | Drawn | Taken | Planned | Pinned | Cycles, planned (a copy) | Iterations: planned, without, pinned |
|---|---|---|---|---|---|---|---|
| flat 9 | 245 | 1 | 1 | 1.096 | 0.961 | 1.032 (0.955) | 2, 2, 2 |
| flat 12 | 434 | 1 | 1 | 0.992 | 0.867 | 0.900 (0.877) | 2, 2, 2 |
| flat 16 | 770 | 1 | 1 | 0.890 | 0.777 | 0.918 (1.026) | 2, 2, 2 |
| flat 24 | 1,730 | 1 | 1 | 0.883 | 0.798 | 0.906 (0.987) | 2, 2, 2 |
| flat 32 | 3,074 | 1 | 1 | 0.849 | 0.774 | 0.889 (1.007) | 2, 2, 2 |
| flat 40 | 4,802 | 1 | 0 | **1.525** | 0.909 | 1.525 (0.999) | 2, 2, 2 |
| flat 48 | 6,914 | 1 | 0 | **1.584** | 0.771 | 1.663 (1.007) | 2, 2, 2 |
| flat 64 | 12,290 | 1 | 0 | 0.965 | 0.455 | 1.045 (1.214) | 66, 65, 66 |
| cube 5 | 377 | 1 | 1 | 0.929 | 0.817 | 1.001 (1.102) | 2, 2, 2 |
| cube 7 | 1,031 | 1 | 1 | 0.839 | 0.743 | 0.869 (0.982) | 2, 2, 2 |
| cube 10 | 3,002 | 1 | 1 | 0.659 | 0.539 | 0.754 (0.898) | 2, 2, 2 |
| cube 13 | 6,593 | 1 | 1 | 0.523 | 0.402 | 0.578 (1.100) | 2, 2, 2 |
| strip 30 | 722 | 1 | 1 | 0.897 | 0.790 | 0.870 (0.976) | 2, 2, 2 |
| strip 100 | 2,402 | 1 | 0 | **1.459** | 0.816 | 1.520 (1.001) | 2, 2, 2 |
| strip 300 | 7,202 | 1 | 0 | **1.467** | 0.853 | 1.475 (0.927) | 2, 2, 2 |
| flat 32, a cell every 4 nodes | 2,306 | 1 | 1 | 0.899 | 0.812 | 0.899 (0.948) | 2, 2, 2 |
| flat 64, a cell every 4 nodes | 9,218 | 1 | 0 | **1.442** | 0.688 | 1.388 (1.041) | 2, 2, 2 |
| flat 100 | 30,002 | 1 | 0 | **2.777** | 1.945 | 4.744 (1.348) | 61, 62, 61 |
| strip 3000 | 72,002 | 1 | 0 | 0.881 | 0.850 | 0.866 (0.963) | 66, 73, 69 |
| cube 16 | 12,290 | 1 | 1 | 0.622 | 0.826 | 0.653 (0.889) | 64, 64, 64 |

**Operating points of MOS1**, which start cold and take 60 to 300 iterations. The two solvers walk different ways to the same point, so one circuit says nothing. Geometric means of those drawn:

| Circuit | Unknowns | Drawn | Taken | Planned | Least to greatest | Pinned | Cycles, planned (a copy) | Iterations: planned, without, pinned |
|---|---|---|---|---|---|---|---|---|
| flat 9 | 245 | 12 | 12 | 1.097 | 0.78 to 3.20 | 0.665 | 1.168 (1.010) | 74, 69, 66 |
| flat 12 | 434 | 12 | 12 | 0.828 | 0.51 to 1.89 | 0.699 | 0.903 (1.106) | 72, 67, 78 |
| flat 16 | 770 | 12 | 12 | 0.626 | 0.20 to 2.42 | 0.491 | 0.670 (1.037) | 90, 123, 89 |
| cube 5 | 377 | 12 | 12 | 0.651 | 0.46 to 1.02 | 0.454 | 0.682 (1.004) | 66, 67, 73 |
| cube 6 | 650 | 12 | 12 | 0.482 | 0.15 to 1.70 | 0.311 | 0.532 (1.019) | 83, 102, 87 |
| strip 30 | 722 | 12 | 12 | 0.724 | 0.25 to 2.68 | 0.683 | 0.790 (0.994) | 75, 78, 93 |
| flat 24 | 1,730 | 6 | 6 | 1.036 | 0.69 to 1.66 | 1.220 | 1.056 (0.966) | 86, 76, 121 |
| cube 8 | 1,538 | 6 | 6 | 0.514 | 0.17 to 1.27 | 0.513 | 0.554 (0.965) | 88, 128, 109 |
| strip 300 | 7,202 | 6 | 0 | **8.051** | 4.70 to 21.85 | 6.017 | 6.048 (1.028) | 308, 282, 258 |
| flat 32 | 3,074 | 6 | 6 | 1.162 | 0.35 to 2.10 | 0.850 | 1.129 (1.017) | 110, 130, 94 |
| cube 10 | 3,002 | 3 | 3 | 0.965 | 0.31 to 4.01 | 0.727 | 0.924 (0.998) | 130, 125, 83 |
| flat 48 | 6,914 | 3 | 0 | **2.778** | 1.40 to 9.99 | 2.261 | 2.908 (0.977) | 207, 166, 162 |
| flat 64, a cell every 4 nodes | 9,218 | 3 | 0 | **1.894** | 0.83 to 4.01 | 1.122 | 2.321 (1.122) | 134, 111, 133 |

**The clock says less** (`timed.sh`, ALONE at the fourth try, 26 December, main 5a88af30; copies 0.986 to 1.006). Seconds over those without it, one worker and four:

| Circuit | One worker: planned, pinned | Four: planned, pinned |
|---|---|---|
| operating point, flat 32 | 0.959, 0.902 | 1.143, 1.071 |
| operating point, cube 10 | 0.779, 0.702 | 1.075, 0.975 |
| 21 points, flat 16 | 0.377, 0.339 | 0.455, 0.408 |
| 21 points, flat 32 | 0.592, 0.561 | 0.702, 0.670 |
| 21 points, cube 8 | 0.319, 0.269 | 0.512, 0.479 |
| 21 points, flat 48, refused | 1.089, 0.608 | 1.172, 0.662 |

So a sweep gains 1.4 to 3 times by the clock too, an operating point at one worker a little and at four nothing. All of this is before the mend.

**The fault: what a refusal cost, until 27 December.** Its trial solves Newton's first step from zero volts with every source on. GMRES calls itself done after 2 steps of at most 45, but the residual worked out anew, summed over all rows against an `abstol` of 1 pA, is 7 to 39 times too large, by rounding alone: ten times the `abstol` gives a tenth of the excess. So the outcome is `exhausted`, `trial` returns null (`src/session/run/admission.zig`, "if (numeric.outcomes[0] != .converged) return null") and throws the count of 2 away. The steps that Newton really takes start near the answer and pass: pinned, 48 a side needs 2 solves, 6 steps and no direct factor.
What it costs then, in shares of a run without the solver:

| | The trial, its tearing, and the direct factor it falls back on | The fixed nodes kept in for it (`fixedNodes`, `.mesh_may_tear`) |
|---|---|---|
| operating points of BSIM4 with 2 iterations, flat 40 and 48, strips of 100 and 300 | 0.41 to 0.51 | 0.01 to 0.18 |
| a sweep of 21 points, flat 48 | 0.03 | 0.01 |
| cold operating points of MOS1, strip 300 | under 0.02 | an iteration costs 5 to 7 times as much, the whole run 5 to 22 times |

The second is the greater one on large meshes: the choice to keep the supply's nodes in is made before anybody knows whether the solver will be taken, and is not taken back. **And the solver has an end of its own:** pinned at 100 a side it needs 1.9 times the instructions, for 11 of its 61 solves do not converge and fall back on a direct factor of the whole matrix; on the strip of MOS1 148 of 237.
The gate watches it by two lines of the ledger, `mesh_sweep_cube` and `mesh_sweep_flat`; the second was one that is refused.

**The mend**, three commits on `mesh-asked`, 27 December. *First,* the solver works on what the split leaves, as every other: the fixed nodes go before anybody is asked, and there is nothing to take back (`torn_krylov.Symbolic.init` reads the reduction; `direct` no longer forbids the two together). *Second,* the trial's count stands where the iteration met what it was asked for, a residual less by `reltol` against its own beginning, and only rounding is left of it (`Outcome.rounded`); the 1 pA is a run's own test and stays as it was. A trial solves nothing directly any more. No rule for the size of a mesh was wanted: at 100 a side the solves that fall back now factor the smaller matrix.
Every circuit of the table that was refused is taken. Instructions over those of a run without the solver, one worker (`torn.py`), the same circuits before and after:

| Circuit | Kind | Before | After | Taken before |
|---|---|---|---|---|
| flat 12, BSIM4 | 21 points | 0.435 | 0.391 | yes |
| flat 16, BSIM4 | 21 points | 0.343 | 0.303 | yes |
| flat 24, BSIM4 | 21 points | 0.533 | 0.228 | yes |
| flat 32, BSIM4 | 21 points | 0.488 | 0.185 | yes |
| flat 48, BSIM4 | 21 points | 1.043 | 0.137 | **no** |
| cube 6, BSIM4 | 21 points | 0.306 | 0.263 | yes |
| cube 8, BSIM4 | 21 points | 0.259 | 0.134 | yes |
| cube 10, BSIM4 | 21 points | 0.239 | 0.098 | yes |
| flat 16, BSIM4 | 201 points | 0.263 | 0.231 | yes |
| flat 32, BSIM4 | 201 points | 0.147 | 0.140 | yes |
| flat 9, BSIM4 | operating point | 1.098 | 1.063 | yes |
| flat 12, BSIM4 | operating point | 0.994 | 0.951 | yes |
| flat 16, BSIM4 | operating point | 0.892 | 0.860 | yes |
| flat 24, BSIM4 | operating point | 0.884 | 0.801 | yes |
| flat 32, BSIM4 | operating point | 0.850 | 0.739 | yes |
| flat 32, a cell every 4 nodes, BSIM4 | operating point | 0.900 | 0.852 | yes |
| flat 40, BSIM4 | operating point | 1.528 | 1.064 | **no** |
| flat 48, BSIM4 | operating point | 1.585 | 0.659 | **no** |
| flat 64, BSIM4 | operating point | 0.965 | 0.580 | **no** |
| flat 64, a cell every 4 nodes, BSIM4 | operating point | 1.443 | 0.715 | **no** |
| flat 100, BSIM4 | operating point | 2.777 | 0.638 | **no** |
| cube 5, BSIM4 | operating point | 0.930 | 0.900 | yes |
| cube 7, BSIM4 | operating point | 0.840 | 0.790 | yes |
| cube 10, BSIM4 | operating point | 0.660 | 0.611 | yes |
| cube 13, BSIM4 | operating point | 0.523 | 0.482 | yes |
| cube 16, BSIM4 | operating point | 0.622 | 0.404 | yes |
| strip 30, BSIM4 | operating point | 0.898 | 0.880 | yes |
| strip 100, BSIM4 | operating point | 1.461 | 0.919 | **no** |
| strip 300, BSIM4 | operating point | 1.470 | 0.951 | **no** |
| strip 3000, BSIM4 | operating point | 0.881 | 0.758 | **no** |
| flat 12, MOS1 | 21 points | 0.426 | 0.366 | yes |
| flat 16, MOS1 | 21 points | 0.331 | 0.285 | yes |
| flat 24, MOS1 | 21 points | 0.346 | 0.198 | yes |
| cube 6, MOS1 | 21 points | 0.287 | 0.235 | yes |
| cube 8, MOS1 | 21 points | 0.138 | 0.110 | yes |

Sixty cold operating points of MOS1, whose Newton takes another way with every solver: 0.90 to 0.55 in the geometric mean, 0.61 of before within a factor of 1.10; the six among them that had been refused 5.08 to 0.90. Single ones are dearer, eight by over 1.3 times (flat 12 2.14, strip 30 2.04, cube 8 1.85, cube 10 1.83), and one falls to 0.05: the mean decides. The answers lie as near to a careful run as before, 1e-8 V at most.
Nothing else is dearer than before. *Third,* for that: the first direction is taken as it is (0462725f, TK6). With the first two alone five sweeps on small meshes had cost 4 to 12% more, since the first solve of a point took 7 to 8 steps for 4 to 5; single precision stays (TK3, K18). No clock was run after the mend.
*Left, not counted since the third:* cold MOS1 at `abstol=1e-15` on meshes of an ohm, 1.15 to 1.25 of before in the mean.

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
| **The torn solver N2** (*stays, 26 December: section 0*): its folder (669), the trial and `mesh_may_tear` in `run`, `meshBlocks`, `Preconditioner` | 900 | it loses on three of its four circuits; six rows. Lost: 627 for 443 ms on a thick array of a cheap device. Won: a session with a mesh leaves its fixed nodes out like any other. `gmres.zig` stays, `periodic` calls it |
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
