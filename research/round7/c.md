# Round 7, letter c: from outside

Raw list: `c-raw.md` (36, committed before the ledger was opened).

## Lines, committed before any run on a runner

Looked at beforehand while writing the programs, so not evidence: logic_100, ring_100, logic_1k, sram_1k, mesh_100, `digital_pll` (the old deck). Not looked at: logic_10k, sram_10k, `digital_pll_use`, `c_chip` (letter c's own circuit; only ngspice ran on it), gain, attack, the small unseen decks. Limit of the added error here: ngspice's own distance on the same grid.

1. **r7c-bend** (defaults: theta 0.03, bend 0.035). Killed if on any case a step or rejection moves, the added error is over its limit or iterations grow by over 1% against ce-budget; or if evaluations fall by under 1.5x on `digital_pll_use` or under 1.25x on any of logic_10k, sram_10k, c_chip. Each addition is judged alone against r7c-bend: `market=1` and `lead=0.5` are dead under 1.1x on `digital_pll_use`, or over the limit anywhere.
2. **r7c-wildfire**, by its bound first. The control notes what a fire that knew the answer beforehand would read of the held factor, lighting the nodes over the larger of the stop and 3% of the sweep's largest update (`would_2`). Entries reached by lists cost some 2.5 times those in slices, and more directions are needed. Killed if that oracle reads over 0.15 of the factor on `digital_pll_use` or on logic_10k. The real program (`gate=.03 down=.1`) runs beside it; it is dead if it does not end, or reads over 0.3 of what the control reads.
3. **r7c-rate** with `rate=.1 far=.3`. Killed if on any case a step or rejection moves, the added error is over its limit or iterations grow by over 1% against `rate=0`; or if directions fall by under 1.25x on `digital_pll_use` or logic_10k.
4. **r7c-screen** (runs with 2). Killed if one screened charge would have set a step, on any case, or if over 0.15 of the charges are still looked at on `digital_pll_use` or logic_10k.
