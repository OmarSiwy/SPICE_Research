# Issues

Faults that are known and not mended: ours first, then others'. What the research tried and why stands in `docs/research/INDEX.md`.
What is found from 27 December 2026 on comes here and starts no work before the paper, unless it makes a published number wrong.

## Ours: a wrong voltage without a warning

All of them at a gate or a wire that nothing but capacitors holds. The commonest, a plain BSIM4 stage told at 0 V, is mended since 27 December: 1,221 of 3,077 were over 1 mV off, now 8, by 3 mV at the most.
- **A wire that only shut devices or capacitors hold, with unequal resistances in it,** may be told at 0 V or off its charge: of 952 drawn circuits 448 are right, 167 wrong and 337 find no point, which is said. In `digital_pll` one wire stands 4.8 mV off and a net behind it 0.11 V (n1614: 0.379 V for 0.490), at rest and in the first nanosecond; the 24 nodes we compare move by 1.4 uV at most. Branch `let-go` mends it and is not ready: `HANDOFF.md`.

- **A MOS1 gate without an oxide on a femtofarad behind 300 kilohm** stands 4.3 mV low, 8.3 at `reltol=1e-6`; 1 of 2,500 drawn circuits, 5 of 6,000 plain stages over 1 mV. The warning names the node. Deck 16. It came with the mend of `gate-level-main`, before which idle resistors chose the state of 133 circuits in 600, by up to 5 V.
- **Two resistances in a row inside one gate** (`rgatemod=1 nqsmod=1` of BSIM-CMG): 0 V for 1.137 V. Deck: `research/stranger/operating_point/decks/11-finfet-gate-told-at-0.cir`.
- **A weak leak, 1e8 to 1e12 ohm, on a wire with a loop in it:** 6 mV to 0.23 V off, 3 of 5,000.
- **A `.tran` whose sources stand still leaves its right point** where a very small resistance ends on a very small capacitor: 1.3 V at 100 micro-ohm on 1 fF, 8 mV at 10 milliohm. The general "may drift" is said.
- **`.option pivtol=1e-20 reltol=1e-9`** puts a floating gate at 0.428 V for 0.273 V.
- **A floating gate of level 1, 2, 3, 6 or 9 with an oxide, where the slow rise of the sources comes nowhere:** its charge is then summed in one leap, 4.24 V for 4.38 beside a stage without any time (`b9 o 0 v=1.65-1.65*tanh(100*(v(x)-1.2))`). The general "no DC current reaches" is said (C14).

## Ours: no answer, and said so

- **Hard circuits beside two bare capacitors** find no operating point: 74 of 192 drawn.
- **A battery or an E source floating inside such a wire, and leaking BSIM4 gates on it:** 34 of 2,700 are refused.
- **A gate that nobody drives stands at the wrong level in some orders of the elements, and the point is called complete.** `digital_pll`, node `n446`, belongs at 0.56293 V: 3.488 V beside a supply of 1.2 V in one order of six (driver of b0cb8d88), 2.6 to 5.0 mV off in three of nine (`main` 230f9ee8, the deck's own order among them). The settling loses the island's charge over its steps. `research/near/orders.py`, `level.py`; found by `research-near`, 28 December.
- **The operating point of `layout_100k`** (162,890 transistors) does not end in 1,500 s at 8 threads. The deck starts with `uic` and is not asked for it; its run is right.
- **A buck converter has no periodic state here:** `BUCK` of `research/balance/decks.py`, a BSIM4 switch, a diode, a coil at 1 MHz. `.hb 1meg 32` gives up after 100 rounds, `.pss 1meg 256` in its second period, both aloud; `.tran` runs it.
- **`.pss`, an `.sens` at a frequency and a sweep by `.dc` beside a node that only capacitors hold** may end without an answer. `.tf`, `.sens` at rest and `.hb` have theirs since 27 December (C20).

## Ours: slow, and by much

- **Transistors that are all unlike lose most of our speed** (28 December, engine 7040abab and 230f9ee8). A geometry is part of a card, and the kernels take eight transistors of one card at a time, so a transistor with a width, an area, a stress or a `delvto`
  of its own is evaluated alone. The suite's clock tree of 666 transistors with every width off by up to 2%: 10 times the instructions (607 M, then 6,191 M; ngspice's stay at 2.5 to 2.9 G by the build), and slower than ngspice. `logic_10k` so: 35 times (2.9 G, then
  104 G, ngspice 139 to 167), because every card was priced once for each other: gone since UC1, 15.4 G are left. Ten widths shared by all cost a quarter more. Extracted layouts with an area for each transistor and Monte Carlo runs are such circuits.
  Of the 174 rows of the final measurement only tiny ones are (`hussamp`, 14 sizes on 16 transistors); from 100 transistors up none has over 0.4 sizes a transistor, and the paper says so (held-out decks were not opened for this). Decks: `spice-work/unlike`. Branch `unlike-transistors`.

- **An `.ac` of a small amplifier takes a fresh pivoted factor at its frequencies** (28 December): the op-amp of `research/sizing`, whose loop a coil of 1 GH opens, 31 thousand instructions a frequency, 19 thousand with a resistor in its place, for 17 unknowns. It is over half of a run of a search or a Monte Carlo there.

## Ours: open questions

- **The operating point of `digital_pll` costs 86% of its run, and how much is a matter of the order in which the elements stand** (main 230f9ee8, one core): 25.0, 25.1, 29.0 and 62.5 G instructions for the whole run with the elements shuffled four ways, 35.7 as the deck has them, of which the point is 30.7 and the 165 time points 4.9. `caravel_clocking`: 12.3 of 17.0 G. Nobody has looked which rung of the climb it is. Found by `research-repeats`, 28 December. The rung is the settling in time (`late.settle`, 98.5% of the point); from the circuit without its wires the count is the same in every order (`rep-start`).
- **A transient behind an ideal transmission line takes too few steps, by the look of the record:** `logic_1k_line` (coverage deck) is 0.53% rms off for ngspice's 0.09%, in 423 points for 5,723; at tight tolerances the two agree. It makes the circuit count as lost in `docs/paper/results.md`. That the steps are the cause is not proved.
- **`buck_converter`, held out: one node's swing is 36% off** the careful run's, ngspice's 8%, though its rms is 10.0% for our 2.7. Lost in `docs/paper/results.md`; the deck was not opened.
- **The command as typed is slower than with `threads=4`** on `logic_10k` (0.185 s for 0.155), `drawn_10k`, `drawn_10k_2ns`, `pll_settled` and `pll` (final measurement, 28 December). Nobody has looked why.
- **`.sens` at such a gate is the slope from the point, as `.ac` is, and no difference of two operating points:** those are two slow rises, 0.823 for 0.855 in one drawn circuit. The guide does not say so.
- **`.ac` beside a floating gate of level 2 or 3** is 1 to 13% from ngspice 47's in 5 of 200 drawn circuits, before the mend of C14 as after it. Nobody has looked.
- **`pc_frame.op` is no line of the ledger,** though it alone shows whether the rise of C14 arrives: once it did not, at twice the instructions, and no test was red.
- **HiSIM2:** the charge of the overlap, and the drain's behind a series resistance, are up to 1.4 and 6% from ngspice's older release.
- **`astar=0` on a MESA card** is refused; ngspice runs it (`tests/mesa/mesa.cir`).

## ngspice 47 has three faults that 44.2 and 45 have not

It is the oracle of most of our judges, so whoever finds it alone against all others looks here first. Found by the conformance suite in four programs (`research/four/README.md`, 27 December 2026).

- **A capacitor by formula with `m=2`** gives tens of thousands of volts, 66,000 for 0.763 by hand, in silence (`tran/behavioural_capacitor`).
- **The slope of `x^y`, `y` a voltage, has the wrong sign at a negative `x`,** in silence (`multi_analysis/bsource_power_ngspice`).
- **gf180's MIM capacitor** stops its reader.

In every release: its small signal is not the slope of its own `.dc` curve for a bipolar with `IRB` or `RBM`, nor for a BSIM4 with `VTL`, by 1 to 12%.

## OpenVAF-reloaded loses a term of a formula

`c*(k*x + y)` gives 0 where `c*k` is 1 and `y` is 0, or may be 0 on one way through the text. Not reported to its makers (the owner, 27 December 2026).

- **Smallest text:** `b = 0.0; I(p, n) <+ 0.5 * (2.0 * a + b);` gives 0 in place of `a`. A module of 17 lines that shows it, and what does and does not bring it out:
  `research/rivals/openvaf_zero_term.txt`.
- **Seen in** openvaf-r as it comes with VACASK b2c1551 and in 24.0.2 and 24.0.2mob as Nix packages them, at every level of optimization.
- **Whom it touches:** nobody who runs `circuit-spice`, for VerA translates our models and reads the line right. It touches our judges: ngspice loads our `.va` files through openvaf-r. The
  construct stands in three of the 47 files that it takes, HiSIM2, HiSIM_HV and HiSIM_SOI, and no fixture is judged by one of those.
- **What to do:** where openvaf-r and VerA agree, all is well. Where they part, work out the line by hand first. Written the other way round, `(2.0 * a + b) / 2.0`, both read it right.

## `.hb`'s Newton has no rule on a node that is sampled fast and held

The BSIM4 switch on 20 fF at 10 MHz (`research/balance/decks.py`) ends in 11 rounds or goes round for 100, by the number of harmonics, the tolerance of its linear solves or how they are helped: no answer at 30 and 31 harmonics before P18, and with the march alone
none at ten other counts. Since P18 a balance that did not end is begun again on the mean alone, so nothing is lost, at up to 2.4 times the instructions. Not looked into: which quantity goes round, and whether a step that is damped or judged by the residual ends it.
