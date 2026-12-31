# For the cleanup: `src/session/run`, `plan`, `sched`, `exec`, `core`, `estimate`, `advise`, `output` with its `measure`, `events`, `solver/integrate`, `tools/`, `build/`, and what stands twice in `tests/`

By reading and by searching for callers in `src`, `tests`, `tools`, `bench`, `research` and `build`, 25 December 2026, on the same tree as [analyses.md](analyses.md). **Nothing was tried; lines are estimates**, code lines without comments and tests, of 15,636 here. Two helpers read the folders; what is marked (r) is theirs and not checked again. `src/measure` and `src/integrate` are `src/text/output/measure` and `src/solver/integrate`.

## 1. `src/estimate` whole

It can go: 222 lines, and no user can reach it. Only `tests/registered.zig` and `tests/shared_factor.zig` import it. The two enums called `Estimator`, the planner's and the operating point's, are their own, and the bench's pin `estimator=multilevel` runs `operating_point.Batch.chord`, never this folder. Lost are ten tests of its own and one on the shared factor, the register's row "Multilevel Monte Carlo", and one of the two tests that hold "Chord on one nominal factor". The idea was killed by its own line on real BSIM4 (r2-B4: 0.2 to 7 times plain sampling, its control variate alone 4 to 94,000). **What must stay is `chord` and its pin** (RM8, 450 to 22.8 ms).

## 2. What can go

*Nothing is lost by these: 680 lines.*

| What | Where | Lines | What shows that it is safe |
|---|---|---|---|
| A batch's `work`, `PatternId`, `Schedule.print`, and with them `evaluations` of all fourteen analyses | `src/session/sched`, `run/root.zig`, `src/analysis` | 150 | the pattern is 0 at its one call; `work` is read by `print` and by tests alone. 23 of the fourteen's 89 are in analyses.md |
| `schema` of all fourteen analyses | `src/analysis`, `registry/analysis.zig` | 34 | no caller at all, not even a test; the 17 of analyses.md on `publish` are taken off |
| Features no one sets or reads (`Hints`, `fast_samples`, `frequencies`, `rightHandSides`, `devices` and others) | `plan/features.zig`, `run/features.zig` | 45 | one maker of features in `src`; the rest are tests |
| The eighteen choices of a plan written three times; `Decided`, `fieldsOf`, `positionIn` | `plan/plan.zig`, `place.zig` | 58 | same names, same order, held by an assertion already |
| `Class` beside `core.LeverClass`; the items A6 and S4 | `plan/registered.zig` | 28 | no rule of the planner asks for either (r) |
| `warped_envelope.zig` | `solver/integrate` | 32 | it has no body |
| `DenseOutput`; `companion.residual`; `coefficients.rate` | `solver/integrate` | 103 | tests alone; they can read `interpolate` |
| The search for the next breakpoint twice; `State.saved` | `clock.zig` | 12 | (r) |
| `scope.zig`; `View` and `integrate.Stage`; `snapshot`, `restore`, `commit`, `discard`, `copyLanes` | `src/base/events` | 80 | `src` calls `settle` alone |
| `linear_only`, `device_touched`, the column `representative`; `precision.zig` but for its type | `src/base/core` | 60 | tests, one program of `research`, and assertions of a constant |
| The set-up of the two trial solves; the ten tables of a run; a pool of one for each worker | `run/admission.zig`, `run/root.zig` | 35 | the set-up compared line by line; a pool of one serves any number of threads (`pool.zig`) |
| `globalIndex`, `lanes.Of`, `onPath`, `Plan.write` and others of a few lines | several | 45 | (r) |

*Taken out on 26 December 2026, branch `clean-run-1`:* every row of this table, 725 code lines of `src` and 218 of `tests`. Two things came out otherwise. The set-up of
the two trial solves stays: what they share, written once, took 37 lines for 25. The search for the next breakpoint was one already (SC23).
*Found on the way, not cut:* `Counts.wide_pairs` with `wide_front` in `sparse_lu/symbolic.zig` and `Kernel.precision` in `front.zig` have no reader any more; `normalCdf`, `tempAt`, `axisAt` and
`goalError` in `src/base/core` have no caller; `core.QuerySchema` has none outside `src/text/output`; `Features.time_steps` is set by tests alone and goes with the estimate by region.

*In scripts and tests, by the way:* `tools/desk/three.sh`, `count.sh` and `alone.py` (74 lines) work on `/home/claude`, which is gone, and nothing calls them. In `tests/`, 335 lines: nineteen fixtures of `tests/registry`, most alike but for one declaration (250 of 442), BSIM4's chain of five built in `ngspice_static.zig` and `ngspice_transient.zig` (22), the amplifier of five in `pole_zero.zig` and `small_signal.zig` (22), the front end's `answer` and `at` in three files (40). By their names and by runs of the same code, no two of the 892 tests say the same of the same code but one pair, "the residual-only mode equals the values", which goes with that mode (analyses.md).

*Done on 26 December 2026, branch `clean-run-4`:* the three scripts, the two circuits (`tests/stages.zig`), nine suites of the front end (`tests/frontend/asked.zig`: the three named here and `line`, `coils`,
`starts`, `switches`, `scatter`, `steps`, by the lead's yes), and the fixtures that must not compile, which borrow what is not their fault from the one that conforms. The two that conform and the two bench cases
stay whole, for each file of a registry is a module of its own and cannot import its neighbour.

*These need the owner's word: 2,280 lines.*

| What | Lines | Why his word |
|---|---|---|
| **In `src/text/output`** (r): `.meas` row by row (430), functions of `.meas` no deck can ask for (365), streams and side files (225), JSON, sweeps and statistics (210), a check before the run and 27 names nobody uses (57), and four smaller (68) | 1,355 | docs/OUTPUT.md: the layer is ESpice's to the byte, "do not edit it". Five rows of the register go, none with a number |
| **In `src/base/core`**, what only those read: `sss`, `normal`, `variants`; `tangents`, `Emir`, goals of a card; `QuerySchema` and some thirty tags of `Kind` | 301 | the same boundary |
| `src/estimate` | 222 | one row |
| The inverted solve forms and the machine file's rows for them; `pattern.build` with `SlotMap`, which the calibration and tests alone call | 162 | three rows; the first needs `solver` as well, up to 565 lines there |
| `Contract`, which only tests set (60); fields of the machine file nobody reads (69); the plan's estimate by region, which the bench's report alone prints (58); `assertLanesIndependent` (48) | 235 | decision 6.3; saved calibrations, for the reader refuses a field it does not know; a column of the bench; an assertion |

*Taken out on 26 December 2026, branch `clean-run-3`:* the last row, 241 code lines. The rules of a finished schedule are checked in `tests/schedule.zig` over 300 drawn rows in two orders, no longer at every
schedule a checked build makes. The machine files under `research/*/runs` keep the old fields: they are records, and this version does not read them.

*Taken out on 26 December 2026, branch `dissection-stays`:* the planner's side of the row on the inverted solve forms. Nested dissection stays as it was (K14). A plan has
seventeen choices now. `pattern.build` with `SlotMap`, the other half of that row, stands: the calibration and tests call it.

## 3. A fault met on the way

`circuit-spice` offers `format=touchstone` and `format=citi`, and no deck gets either: a two-port with `.sp` ends with `NotSParameterData`, exit code 2, where `csv` writes it. `text/netlist/ports.zig` names the columns `s_1_1`, and `output/plot.zig` asks for `S(1,1)` or `v(S_1_1)`. Mend the names on the way out, or drop some 150 lines.

## 4. The traps

- **`kind_name`** looks unused and is what makes every handle a type of its own.
- **`Prerequisites.max`** and `rows_per_query`: see analyses.md.
- **`Integrator`** has one value beside `none`, and `Plan.workers` reads `none` (KR7, 0.92). **`window_proven` is false for ever**, and the advisor reads why (TW9). So no user's deck runs in a window of steps, and what mends the loop does not hold there by itself (C12, a run begun anew): whether `src/analysis/window` is worth its lines on a CPU is open.
- **`vector_entry` is 0.25 before a run and 0.15 in it:** with one price 1.07 times as long (HF9). **`mayReplay` repeats `bypassOf`**, for it runs before a plan exists (DN1).
- **`blocksOf` and `dropBlocks`:** 1.06 times as long without (GA4). **`tiedOf`:** 43.2 to 4.4 s (AS2). **`minimum_degree_once`:** 5.53 to 4.61 s (SO2).
- **`capability` is asked behind a card's pin alone:** 0.3 to 0.46 s a process (FC14).
- **The pool's two loops, the caller's own share and the exit at one worker:** 0.90 us a meeting (TM1, TM2); the exit is there for right answers too.
- **`Width.built`:** 112 to 81 s of compiling (ML12). **`Memory` beside an arena:** 0.973 (KM1).
- **`boundGroup` has every formula twice:** 139 to 58 us (GA2). **`Past.accept` swaps planes for one lane:** 18.2 to 1.7 us (SC3). **The short ways of `moveLanes` and `stepsOf`:** 0.967 and 0.943 (RB7).
- **`0.08333333333` is ngspice's digits** (R4), and `State.target` beside `time + step` lets a breakpoint be reached to the bit.
- **`output/measure` keeps C's and ngspice's digits:** `Cross.first` skips the first interval, `Integ` holds three sums, `Sci` counts in big integers.
- **`machine.parse` refuses a field it does not know:** one taken out breaks shipped files and saved calibrations.

## 5. Architecture: three proposals

1. **Let the output layer thaw.** It is 4,133 lines and holds 500 more in `src/base/core` in its shape; 1,656 of the two serve nobody. Once that is allowed, `.meas` can give numbers first and text after, `Session` can become one function, and the measure types can move out of `core`: 140 lines more. *It moves* the comparison with ESpice's files, which ends; `tests/output_round_trip.zig` then stands alone for the formats.
2. **One row an item in the planner.** Class, features and proof stand in an enum, two switches and a set: one table, 40 lines beyond those above. *It moves* `tests/registered.zig`. *Done on 26 December 2026, branch `clean-run-5`:* `Item.row`, one row an item. Little was left of the 40, for the contract and two items had gone before.
3. **One command line.** `circuit-core` (221 lines) reads a plain dump; `circuit-spice` reads decks and already takes the other's calibration. With `estimate` and `calibrate` in `circuit-spice` some 160 lines go. `description.zig` stays: the front end's tests read circuits back with it. *Not sure:* what the owner shows of a small front end is this program (EXTENDING.md). *Not taken, 26 December 2026 (the lead):* some 55 of the 221 lines would have moved (`calibrate`, its folder, reading it back, `estimate`), so some 165 would go, by reading alone. For those `circuit-core` is
   the only command line that takes pins, and so the only way to a card without writing code; the only writer of the log from which the forecast learns a machine (`forecast/history.zig`, 172 lines, would be left to tests); what
   `research/forecast/first_day.py`, `accept.py` and `judge.sh` call; and the small example of a front end in EXTENDING.md.

**Files with two owners:** `run/root.zig`, at the 500 lines the style allows, holds the public types, the spine and publishing; `run/admission.zig` rules of the planner and two trial solves; `events/state.zig` is the assembly's alone; `output/measure/card.zig` computes and prints.

**The order to read in:** `core/handles`, `pattern`, `circuit`, `lanes`; `exec/pool`, `run`; `sched`; `plan/features`, `plan`, `place`, `registered`; `integrate/policy`, `clock`, `past`, `companion`; `run/topology`, `admission`, then `run/root` from `runSession` to `runLanes`.

## 6. The sum

| | Lines |
|---|---|
| Nothing lost | 680, and 410 of scripts and tests |
| With the owner's word: nine rows of the register, the frozen layer, one decision | 2,280 |
| The three proposals beyond that | 340 |
| **All** | **3,300** of 15,636, and 410 of scripts and tests |
