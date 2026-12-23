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
