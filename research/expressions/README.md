# A value that follows a voltage: what it takes

24 December 2026. The lead has chosen (section 6). When this was written nothing was built. Oracle: ngspice 47. Kits: gf180mcuD (volare c6d73a35), sky130A (ciel 8afc8346).
Times: Ryzen 9 3950X, one core, alone on it. Line counts marked "est." are my estimates; every other number was counted or measured.

## In short

| Step | Where | Lines, est. | What it opens |
|---|---|---|---|
| 1. A product with a zero is a constant | the reader | 30, and tests | 15 of gf180's 29 rows, tried: all `same`, to 3e-14 of the curve. Four more then stop at `mulu0` |
| 2. The reader writes a tape, and `models/bsource.va`, which is here, runs it | the reader; three names in the default build | 300, and tests | the other 10 rows of gf180, 13 of SkyWater's 14 (step 1 has the last), B, E and G by value |
| 3. A hand-written device for the same tape, over lanes | `src/device/models/` | 250 with tests | nothing new: the evaluation in some 5 ns for 181 |

**I would build 1 and 2, and 3 only when a circuit asks for it.** No step needs a line in `src/device/contract.zig`.
"Opens" means that this refusal is gone. What a deck meets next is not known before it runs, as `mulu0` shows.

## 1. What the kits really ask

Counted in the files the kits' own libraries read, after step 1:

| Kit | Elements by voltage | A constant after step 1 | Left | Largest tape |
|---|---|---|---|---|
| gf180 | 47 | 37, every resistor of the form `r (1 + a v + b v^2)`: the kit writes `r_vc1=0` and `r_vc2=0` in all of them | 8 capacitors `a + b tanh(c v + d)`, 2 drain resistors by another voltage | 12 operations, 1 voltage, 5 constants |
| SkyWater | 11 | 1, `pfet_20v0`: its terms are written `0*(...)` | 2 varactor charges, their 2 series resistors, 4 drain resistors of the 20 V transistors, `res_xhigh_po`, `res_iso_pw` | 57 operations, 4 voltages, 13 constants |

So the formula named in the request has no element left that needs a device. ngspice 47 drops a product with a constant zero as well (`inpptree.c`, `mkb`).
What is left has 8 shapes in 20 elements.

Step 1 was tried on a copy of the kit with the zero terms struck out, with today's program: 15 devices `same`. `nfet_03v3_dss`, `nfet_06v0_dss` and
the two `pfet` like them then stop at `'mulu0' is no parameter of bsim4va`, as five other transistors of the kit do.

The corpus: 69 decks with 128 such elements, 99 of them B sources (85 of a voltage). For 25 decks it is the first thing refused. Median 5 operations, nine in ten at most 11, three over 64; four were not read by my count. Five are inductors by a current, which stay refused by name.
`research/frontend/forms.md` counts the refused decks alone: 67 with 136 elements. By its forms polynomials serve 49 of them and no kit device; a tape serves all but memory and those inductors.
It lists gf180's resistors as pieces, for they are written with `abs`; their zeros are what step 1 sees.

## 2. The form in the core

A resistor `v / (r (1 + a |v| + b v^2))`, 16 operations, in a chain of 1,000 with a capacitor each:

| Form | Evaluation, ns an element | With the rest of the step, about 24 ns | New shapes | A user needs |
|---|---|---|---|---|
| a plain resistor, to compare | 0 | 18 | | |
| `bsource.va` as it is | 181 | 205 | none | nothing |
| a tape over lanes, slopes forward | 4.7 | 28, computed | none | nothing |
| a table, one kernel a formula | 0.8 | 24, computed | a kernel each: 8 for these two kits, and none serves a B source | nothing |
| a generated `.va`, compiled | about the table's | about the table's | none | VerA and a Zig compiler: 411 MB as installed here, and a compile for every new formula |

- **The table** is 4 ns faster than a tape in a step of 28, for one more kernel a formula. Not worth it.
- **The compiler** gives the same speed as the table and takes the most from the user. Not worth it.
- **The tape** is the only form that takes any formula. Its order of operations is the same for a whole batch, so it is dispatched once for 8 lanes. The bench agrees with the
  hand-written kernel to 5e-16 in value and slope. With tanh and exp, 23 operations take 27 ns, for `@exp` over lanes calls the scalar function; the core's own exponential was not tried.
  With four voltages in place of one, 16 operations take 9.4 ns.
- **Why `bsource.va` is slow:** 74 ns for 3 operations, then some 8 ns for each more. It carries ten derivatives, and its constants are the card's, so each geometry is a card of its own.
  SkyWater's largest, 57 operations, would take some 500 ns (extrapolated). It holds 64 operations, 32 constants and 8 voltages: both kits fit.

What of the reader is shared: `src/frontend/expression.zig` computes while it reads and keeps no tree (NL3). Its grammar, names, `.func` calls and scopes serve both. What
changes is what a value is: a number, or a place in the tape. Two numbers still give a number, so step 1 is the first part of step 2.
Not shared is the arithmetic, for ngspice has two: in a source's formula `a/b` is `a/(b + 1e-32)` and `ln(0)` is -1e99, and it has `u`, `uramp`, `pwl` and `ddt`, which a parameter has not.
`ddt` stays refused by name. `time` works in `bsource.va`; the contract gives a hand-written device no time, so such a formula would stay with `bsource.va` after step 3.

## 3. What a step pays, and what the solver sees

- **Iterations.** The chain of plain resistors takes 316, with any formula 614, `v/R` among them: a linear circuit is solved once a step, any other at least twice. The matrix is factored again at
  each. That is the greater part of the price in a circuit of resistors alone (some 17 ms for 5.7, computed for step 3), and nothing in one with transistors, which pays it already.
- **Replay** sees a fixed pattern with new values, as from any device. Voltages a formula does not use are tied to ground and leave no entry.
- **The held factor** (HF2) takes a resistor by its own voltage as a branch with its mean conductance; the kits' bend is small, `res_xhigh_po` and the varactors' resistors not yet looked at.
  A slope by a third node leaves nothing in the held matrix, as a transconductance does.
- **A voltage by value (`E`, `B v=`) has a current whose row reads a third node, and that refuses the held factor for the whole circuit** (HF13). `logic_10k` without it takes 6.6 times as long at one
  worker. 91 of the corpus's 128 elements are of this kind. A small macro model does not care; one in a large circuit does. Not solved here.
- **Noise.** ngspice 47 gives a resistor by formula none unless it says `noisy=1`: 0 V for 64 uV on a 1 kOhm and 1 pF, also where the formula is a constant. A folded resistor
  here keeps its thermal noise, for a real one has it; `noisy=0` makes it quiet, by a `vccs` between its own two nodes, the same conductance without noise. The corpus' deck for
  ngspice's rule (`noise/behavioural_resistor_noiseless.sp`) is wrong by that and stays so.
- **The kink of `abs`, `min` and `max`** stands at 0 V, where a circuit starts. ngspice's slope there: of `abs` 0, of `min` and `max` at a tie the second argument's (`inpptree.c`, `PTdifferentiate`).
  `bsource.va` takes 1 and the first argument's. For a resistor `v / (r (1 + a |v|))` both give `1 / r`, for `v` is 0. It moves an answer nowhere, only where Newton goes next.

## 4. A capacitor by voltage, and its charge

ngspice 47 has two rules (`inpcom.c`). `c=` becomes `c(v) dv/dt`, which does not keep its charge. `q=` becomes the derivative of the charge, which does.
gf180's `cap_nmos_03v3`, ten periods of 1 MHz from 0 to 3.3 V, the current integrated in the circuit; what is missing at the end, in parts of one swing of charge:

| Drive | Points | `c=` | `q=` |
|---|---|---|---|
| pulse, edges of 100 ns | 759 and 675 | 12% | 3e-14 |
| pulse, edges of 100 ns | 2,250 and 2,145 | 0.37% | 8e-14 |
| sine | 508 | 0.008%, and 0.24% on the way | 1e-6, and 0.002% on the way |

**Right is `q(v)`, the integral of `c`.** How to have it:

| Way | Keeps its charge | Cost | Error |
|---|---|---|---|
| the reader integrates: polynomials, and `tanh` of a line, whose integral is `ln cosh` | yes | one tape, est. 60 lines | none |
| Gauss points from 0 to `v` at every evaluation | yes | 16 tapes for one | 0.05% of the swing in charge, 0.7% in slope |
| Gauss points over each step | no | 3 tapes | 3.6% after ten periods at 8 points an edge |
| `c dv/dt`, as ngspice | no | one tape, a node more | the table above |

Meyer's path sum (`mos1.va` and the like) is the fourth way: the mean of two capacitances times the step in voltage. It would carry `c dv/dt` as it stands, and lose as much:
12% on the 759 points above, 18% on the 675.

I would take the first: it covers the 8 capacitors of gf180 and those of the corpus that follow their own voltage, and SkyWater writes charges already. Another shape is refused by name, with "write it as q=".
A capacitance by *another* node's voltage has no charge of its own, so there only `c dv/dt` has a meaning. The corpus has it in two decks, the kits nowhere: refused by name too.
Against ngspice the capacitors will differ by what ngspice loses, so their oracle is the closed form and ngspice's own `q=`.

## 5. The oracle

| What | Held against |
|---|---|
| every kit device opened | `research/frontend/kits.py`, ngspice 47 on the kit's own bench |
| B, E and G by value | `research/frontend/corpus.py`: 0 worse, and the 25 decks |
| each operation of the tape, its edges among them | ngspice 47 on a deck of one source each; `bsource.va` for step 3, bit for bit where both have the operation |
| slopes | central differences of the values |
| charge | the closed form after whole periods: nothing missing |
| the constant of step 1 | the same deck with the number written out: the same bytes |

## 6. Decided by the lead, 24 December 2026

1. Both steps. Step 1 is built apart (branch `zero-volts`); step 2 follows on it.
2. `bsource`, `bsource_i` and `bsource_q` are in the default build if the three compile in under some ten seconds of one core. Else only with `-Dmodels=all`, and the reader says how to get them. To be measured.
3. A folded resistor makes its thermal noise; `noisy` is read and `noisy=0` obeyed; the guide says where ours differs.
4. Step 3 starts when these evaluations are over a tenth of a run, on a real circuit.
5. The charge is kept: polynomials and `tanh` integrated exactly, other shapes of `c=` refused by name. The guide says what ngspice loses, for a user will compare.
6. What a voltage by value costs the held factor is request 72.

## What was not looked at

A card: no production model has an entry there (request 46), `bsource.va` neither. Newton on formulas with corners (`min`, `max`, `abs`), alone or in a loop with gain. Vendor macro models: none was run.

## What came of it, 24 December 2026

Steps 1 and 2 are built (DECISIONS NL15, NL17; `src/frontend/formula.zig`, `behaviour.zig`, `tests/formulas.zig`). Lines for the log of trials, to move to `docs/research/16-log.md` once that page is in main:

| Date | What | Number | Where |
|---|---|---|---|
| 24 December | a formula as a tape in `bsource.va`, taken | 43 formulas within 1e-9 of ngspice 47; 74 ns an evaluation for 3 operations and some 8 for each more | here, section 2 |
| 24 December | a kernel a formula, and a tape over lanes, not built | 0.8 and 4.7 ns an evaluation in a scratch bench, beside 24 for the rest of a step | here, section 2 |
| 24 December | the compile time of `bsource`, `bsource_i`, `bsource_q` | 15.2, 15.6 and 13.1 s of one core, every run disturbed | DECISIONS NL17 |
| 24 December | BSIM-CMG without a kernel, taken for its answers | 17.8 s for ngspice's 5.0 on 1,000 of ASAP7's transistors, one core | [finfet](../finfet/README.md) |
