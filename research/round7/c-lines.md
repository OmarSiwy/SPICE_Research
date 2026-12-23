# Round 7, letter c: from outside

Raw list: `c-raw.md` (36, committed before the ledger was opened).

## Lines, committed before any run on a runner

Looked at beforehand while writing the programs, so not evidence: logic_100, ring_100, logic_1k, sram_1k, mesh_100, `digital_pll` (the old deck). Not looked at: logic_10k, sram_10k, `digital_pll_use`, `c_chip` (letter c's own circuit; only ngspice ran on it), gain, attack, the small unseen decks. Limit of the added error here: ngspice's own distance on the same grid.

1. **r7c-bend** (defaults: theta 0.03, bend 0.035). Killed if on any case a step or rejection moves, the added error is over its limit or iterations grow by over 1% against ce-budget; or if evaluations fall by under 1.5x on `digital_pll_use` or under 1.25x on any of logic_10k, sram_10k, c_chip. Each addition is judged alone against r7c-bend: `market=1` and `lead=0.5` are dead under 1.1x on `digital_pll_use`, or over the limit anywhere.
2. **r7c-wildfire**, by its bound first. The control notes what a fire that knew the answer beforehand would read of the held factor, lighting the nodes over the larger of the stop and 3% of the sweep's largest update (`would_2`). Entries reached by lists cost some 2.5 times those in slices, and more directions are needed. Killed if that oracle reads over 0.15 of the factor on `digital_pll_use` or on logic_10k. The real program (`gate=.03 down=.1`) runs beside it; it is dead if it does not end, or reads over 0.3 of what the control reads.
3. **r7c-rate** with `rate=.1 far=.3`. Killed if on any case a step or rejection moves, the added error is over its limit or iterations grow by over 1% against `rate=0`; or if directions fall by under 1.25x on `digital_pll_use` or logic_10k.
4. **r7c-screen** (runs with 2). Killed if one screened charge would have set a step, on any case, or if over 0.15 of the charges are still looked at on `digital_pll_use` or logic_10k.

**Read 23 Dec, 05:30** (`logs/c-first.txt`): 1 fails by a hair (logic_10k 1.246x; the others 1.36, 1.44, 1.75x), its `market=1` stands (1.11x more), `lead=0.5` is dead; 2 is killed (0.298 on `digital_pll_use`); 3 and 4 stand.

**Line for the four that are left, together, committed before the run.** r7c-bend with `market=1`, r7c-rate with `rate=.1 far=.3`, and r7c-screen, against ce-budget and `rate=0`, on circuits none of them has seen: `caravel_clocking_use`, u_logic_2k, u_ring_600, u_wired_mesh, u_ring_10k, u_sram_10k, u_logic_10k; and once on `digital_pll_use` and logic_10k. They stand together if on every one no step or rejection moves, the added error is inside its limit, iterations grow by at most 1% and no screened charge would have set a step; and if on `caravel_clocking_use` evaluations fall by 1.5x and directions by 1.25x.

**A price nobody had asked for, 05:45.** On `digital_pll_use` half of all transistor visits land on a parabola: 7.4 million tangents written to save 1.3 million evaluations. `lazy=1`: a tangent serves as a straight line from where it touched while its rest and the parabola's together fit the budget. **Line, before a runner has seen it** (looked at: logic_1k, `digital_pll`): against `market=1` alone, on `digital_pll_use`, logic_10k, u_ring_0v7, opamp_open, latch, c_chip: no step moves, added error inside the limit, evaluations within 2%, and at most half the tangents on `digital_pll_use` and logic_10k.

**Read 23 Dec, 06:35** (`logs/c-second.txt`). Together: FAILS. No step moves, every added error is inside its limit (0.094 at worst), no screened charge would have set a step, evaluations 1.66x and directions 1.46x on `caravel_clocking_use`; but iterations there grow by 2.7%. Taken apart: the rate alone gives +1.2%, the patches alone +0.1%, bend with market 0. The rate is out. Lazy: FAILS on logic_10k (0.59 of the tangents, half asked), passes on `digital_pll_use` (0.38); accuracy and evaluations hold everywhere.

# Idea 6, one loop a step (r7c-one), 23 Dec

**The method.** Flexible GCR over all of a step, its residual replaced by the true one between directions, the images of the kept directions brought exactly to the present matrix through the awake transistors' cells. It is not the chord nor Anderson, which were closed at one full evaluation an application and a matrix guessed from differences: here a refresh evaluates awake transistors only, comes a few times a step, and every image is that of the exact Jacobian of the present models.

**What a refresh is.** One round of the testbed: test every transistor, evaluate the awake, assemble each device's own cells, one residual. So refreshes a step are iterations a step, and they are not cheap: in candidate A assembly and test take 170 us a round on `digital_pll_use` (EPYC 7763: 443 + 80 ms over 3,074 rounds), 2.7 directions of 63 us, without the evaluations.

**Lines, committed before the first run of this program anywhere** (it has not been compiled when this is written).

*Choice.* `eta` of 0.1, 0.03, 0.01 on circuits that judge nothing: logic_1k, sram_1k, ring_1k, sampler_1k and the old `digital_pll`. Of those with every added error inside the limit and evaluations at most 1.15 of the control's in each case, the one with the least directions + 2.7 refreshes, geometric mean over the five against the control. `keep=0` beside it says what keeping the directions gives beyond the looser stop. Control: candidate A's solve (r7c-rate with `rate=0`).

*The line.* The chosen setting, once, on `digital_pll_use`, `caravel_clocking_use`, logic_10k, sram_10k, ring_10k, c_chip, ring_100, logic_100, sram_100, sampler_100, gain, attack, and the six small unseen decks of the first turn. It stands if
1. directions a step are at most 0.7 of the control's on both layouts;
2. evaluations are at most 1.15 of the control's on every case;
3. steps and rejections are the control's on every case;
4. the added error is inside ngspice's own distance on the same grid on every case.
Refreshes a step are reported and priced; they are in no line, so the price decides whether it is worth building: the loop in ms must fall by a tenth on `digital_pll_use`.

*Patches on top* (`far=.3`), the same cases. They add to the one loop if directions fall by a further 1.15x on both layouts, with 2 to 4 held against the control; under 1.05x they eat the same gain; between, both are said. Beside it their own line, for the patches alone in candidate A (`rate=0 far=.3`): the first turn has seen the two layouts, so it is judged on circuits it has not: `caravel_clocking` and `digital_pll` as they toggle, u_logic_2k, u_ring_600, u_ring_10k, u_logic_10k: iterations within 1%, 2 to 4 held, and directions 1.15x fewer on both layouts.

**The choice, by its rule** (`logs/c-one-choice.txt`): directions + 2.7 refreshes, geometric mean over the five: 0.868, 0.849 and **0.843** of the control for `eta` = 0.1, 0.03 and 0.01. All kept the grid, evaluations at most 1.05, added error at most 0.034 of the limit. **0.01 is judged.** On the old `digital_pll` it makes 0.693 of the control's directions, so the 0.7 of the line will be close. `keep=0` at 0.03 costs only 0.4 to 11 points more directions (geometric mean 0.773 against 0.730): most of the gain is the stop, not the kept space, whose upkeep is not in this measure. So `keep=0` runs beside the judged setting at 0.01, for the price; it is not judged by the line.

**Read, 23 Dec** (`logs/c-one-judged.txt`). **The one loop FAILS its line**: 0.761 of the control's directions on `digital_pll_use` and 0.798 on `caravel_clocking_use`, where 0.7 was asked. 2 to 4 hold on every case (evaluations at most 1.043, no step or rejection moved, added error at most 0.107 of the limit). The kept space gives 3 and 2 points of that, and its upkeep moves four times as many vector places as all plain directions of `keep=0` together: it does not pay. **The patches add**: 0.593 and 0.614, a further 1.28 and 1.30x. **The patches alone pass their own line**: 1.18 and 1.25x on the two toggling layouts, iterations within 0.2%, everything else held.

*Why it failed.* The second round still takes 10.4 directions of the 19.3. It is solved to the strict stop because no update is over 3 tests, yet it is accepted once in 1,013 steps: a voltage is between 1 and 3 tests off, or a source current still moves.

**Second form, committed before it has run anywhere.** `certain=1`: a round stops early wherever ngspice's own test refuses it as it stands, asked of the update in hand (every voltage, every source current, limiting, two rounds at least). No guess and no new number; `keep=0`, `eta=0.01` as before. The line of the one loop, unchanged (0.7 on both layouts in use, 2 to 4), on the same cases and on circuits this idea has not seen: `digital_pll` and `caravel_clocking` as they toggle, u_logic_2k, u_ring_600, u_ring_10k, u_wired_mesh and `c_chip_2`, another seed and shape of letter c's chip. On those 2 to 4 are judged. Both layouts have been seen by the idea, if not by this form, and that is to be said beside the result. With `far=.3` the same, and the rule for "adds" as above.
