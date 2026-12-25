# Are a model's partials the slopes of its currents, on cards that switch its physics on?

24 December 2026. MOS level 1 had a body slope that was no slope, and no test saw it: a default card has `gamma` 0 (request 67). The
question here: which other model hides one behind its default card, and would the suite see it.

## The three models that leave a slope out on purpose

`hfet1`, `hfet2` and `mesa` stage their gate capacitances without the capacitance's own slope, by a mark in the file (`vera_nodiff`), as
ngspice's C does. The answers are right, and so is a small signal, for at the point a model remembers that slope has nothing to act on.
Newton's method is what gets a direction that is not the slope. M13 says a partial is the slope of its current, but here the slope can turn
negative on a wide step, where the capacitance never does, so taking the mark out may cost iterations.

*The line, written before the change is run.* Five circuits: a ring of 11 and a chain of 10 MESFET inverters (`mesa`), a chain of 10 of
`hfet1`, a chain of 10 and a ring of 11 of `hfet2`. Without the marks:
- Newton's iterations over the five together at most those of before, and on none over 1.05 times.
- Steps, taken and refused, within 2% on each; every run ends.
- The rms error against a run at `reltol` 1e-6 at most 1.05 times that of before, on each.
- No deck of the corpus worse.
- `tests/models.zig` holds the three without a gap in its list, `hfet2`'s drain current apart, whose cause is still to be found.
A miss of any of these, and the marks stay and the list says why.

*The result: missed, so the marks stay.* `reltol` 1e-3; ngspice is 47 with KLU, on the same circuits.

| Circuit | Steps taken and refused, with the marks | without | Iterations with | without | rms error with, volts | without | ngspice |
|---|---|---|---|---|---|---|---|
| `mesa` ring | 516 + 0 | 516 + 0 | 1,953 | 1,825 | 0.0375 | 0.0374 | 0.0375 |
| `mesa` chain | 524 + 0 | 524 + 0 | 1,229 | 1,206 | 0.0017 | 0.0017 | 0.0017 |
| `hfet1` chain | 576 + 21 | 528 + 2 | 2,018 | 1,322 | 0.0044 | **0.0139** | 0.0140 |
| `hfet2` chain | 567 + 17 | 530 + 3 | 1,953 | 1,463 | 0.0082 | **0.0179** | 0.0179 |
| `hfet2` ring | 599 + 39 | 516 + 0 | 3,910 | 2,397 | 0.0141 | **0.1171** | 0.1163 |

Without the marks Newton takes 26% fewer iterations and the error is ngspice's, within 1%. With them Newton fails now and then, each failure cuts the
step, and the shorter steps make the smaller error: it is better than ngspice's by luck. The line asked for today's error, so it is missed. The corpus was not run.
The reference is our own run at `reltol` 1e-6. ngspice's careful run is within 2.5 mV of it on four circuits; on the `hfet2` chain it stops at 1 ns, and at 1e-5 is within 0.7 mV.

## Complete partials and a step bound of their own

*What is known.* With the marks the three take shorter steps only where Newton fails. Without them they take ngspice 47's steps with ngspice's error, within 1%, on five circuits. ngspice's own rule for a HEMT tests `qgs` and `qgd` apart (`hfettrunc.c`); our sum at a node tests both, at the source and at the drain, and their sum at the gate, so that rule alone could only lengthen a step.
200 HEMT inverters in a row take 2,895 evaluations of every transistor where ngspice takes 1,371 (DECISIONS M17). [Wrong, found below: ngspice 47 does not solve that circuit.]

*The question.* At one error, is a complete partial with a tighter bound on the step cheaper than a mark that makes Newton fail?

*The line, written before the sweep is run* (25 December 2026). The five circuits above and the 200 inverters, with the marks and without, at `trtol` 7, 5, 3.5, 2.5, 1.8, 1.3 and 1; the error against our own run at `reltol` 1e-6, `trtol` 1. On each circuit the iterations each way needs for the error that today's default has, read off its curve (straight between points in the logarithms).
- Without the marks at most 0.85 of today's iterations at that error, the geometric mean of the six, and no circuit above 1.00: then the three get a step bound of their own, the marks go, and the corpus and `tests/models.zig` judge that.
- Otherwise the marks stay, and the page says what the error costs each way.
Beside it, for whoever decides what error is asked: without the marks at `trtol` 7, whether each circuit's error is at most 1.02 of ngspice 47's as it comes.

*The result: missed* (`steps.py`, 25 December 2026; the same after `hfet2`'s mend). Complete partials reach today's error at no `trtol` on three of the six, so by the line the marks stay. What the sweep shows besides:
- **`trtol` hardly speaks here.** The deck's print step bounds the steps: some 520 to 530 for 500 prints. On the MESFET ring every `trtol` from 7 to 1 gives the same 516 steps, bit for bit. A step bound of the devices' own has nothing to hold.
- **The error is lateness, not shape.** Every swing is right within 0.11% either way.
- **One run says little.** Where the points fall moves the error twofold and more, so the table is of 40 runs each way, all tolerances moved together by 0.8 to 1.25 (`moved.py`, on models with `hfet2`'s mend of 033e5beb). The middle run; in brackets the least and the most:

| Circuit | iterations: marks | complete | ngspice | rms error, V: marks | complete | ngspice |
|---|---|---|---|---|---|---|
| `mesa` ring | 1,504 | 1,513 | 1,949 | 0.0369 | 0.0358 | 0.0373 |
| `mesa` chain | 1,113 | 1,112 | 1,324 | 0.0017 | 0.0017 | 0.0017 |
| `hfet1` chain | 1,786 | 1,281 | 2,026 | 0.0089 (0.0044, 0.0098) | 0.0129 (0.0114, 0.0160) | 0.0137 (0.0120, 0.0163) |
| `hfet2` chain | 1,887 | 1,472 | 1,932 | 0.0088 (0.0047, 0.0150) | 0.0164 (0.0089, 0.0220) | 0.0163 (0.0141, 0.0184) |
| `hfet2` ring | 3,904 | 2,397 | 3,278 | 0.0151 (0.0072, 0.0221) | 0.1129 | 0.1120 |
| `hfet1`, 200 loaded | 2,166 | 1,018 | 2,336 | 0.0020 (0.0019, 0.0024) | 0.0084 (0.0045, 0.0108) | 0.0092 (0.0075, 0.0108) |

  The ring's 0.11 V is a period 0.86% short, ngspice's 0.85%, with the marks 0.24% long.
- **Complete partials have ngspice's error:** pair by pair 0.96, 0.96, 0.96, 1.03, 1.01 and 0.99 of it, at 0.47 to 1.01 of today's iterations. The line beside, 1.02 on each, is missed by `hfet2`'s chain.
- **The marks' smaller error is Newton's failures cutting a step below the print step, and it goes with the print step.** At a half and a quarter of it both ways have nearly the same error (one run each):

| Circuit | at the print step: marks, complete | half | a quarter |
|---|---|---|---|
| `hfet1` chain | 0.0040, 0.0131 | 0.0067, 0.0057 | 0.0030, 0.0027 |
| `hfet2` chain | 0.0081, 0.0218 | 0.0066, 0.0067 | 0.0035, 0.0032 |
| `hfet2` ring | 0.018, 0.113 | 0.038, 0.040 | 0.017, 0.017 |
| `hfet1`, 200 loaded | 0.0019, 0.0049 | 0.0034, 0.0044 | 0.0026, 0.0026 |

  In these runs halving the step with the marks gives a worse answer on three of the four; with complete partials the error falls every time.
- **Where the iterations go** (200 loaded): 433 steps tried at 5.0 iterations with the marks, 332 at 3.1 without. Of the 1,140 saved some 830 are passes a step and 310 are steps.
- **ngspice 47 does not solve the last circuit.** Its outputs rest at -0.28 and 0.00 V under a supply of 2 V, and nothing switches: its HFET1 never resets the flag of a reversed channel, so every transistor after one is taken as reversed. Its head (5314f238) starts at 1.96 and 0.21 V, as ours does. Its rows above are the head's; on the other five both releases give the same.

*The clock against a release that solves it.* The 200 inverters, analysis alone, one quiet core, three turns that agree within 1%:

| | with 60 ohm | without |
|---|---|---|
| ours, the marks | 684 ms | 476 ms |
| ours, complete partials | 409 ms | 365 ms |
| ngspice's head | 665 ms | 548 ms |
| ngspice 47, a wrong answer | 378 ms | 240 ms |

*Taken* (25 December 2026, DECISIONS M18): ngspice's error is what the owner asks for, so the marks are out. An accuracy that is an accident is no property. By `ab.py`, nine pairs on one core, alone, a second copy of the old program within 0.005:

| Circuit | before | after | |
|---|---|---|---|
| `mesa` ring, chain | 9.96, 7.21 ms | 10.22, 7.34 ms | 1.02, 1.02 |
| `hfet1` chain | 14.95 ms | 11.84 ms | 0.79 |
| `hfet2` chain, ring | 13.33, 26.41 ms | 11.08, 17.61 ms | 0.83, 0.67 |
| `hfet1`, 200 loaded | 696 ms | 412 ms | 0.59 |

The MESFETs save no iteration and compute a slope more. The sweep of `sweep.py` over the three (2,885 cards that run) names cards nobody writes, a permittivity of 1e-3 F/m or a velocity of 1 m/s, and no card of the corpus' 19.

## The survey: no other model hides one

`card-slopes` (driver.zig) reads decks and holds each partial of each card to the central difference of its value, at 96 random points, from 0 to 1.2 V and from
-3 to 3 V, at the point the model remembers and a step away from it. `sweep.py` gives it a sensible card a model and switches every parameter on in turn, with 18 values each.

- The corpus: 1,098 decks, 573 of them refused by the reader. Wrong: the three above, and one BSIM4 card (below).
- The sweep: 21 models, 42,122 cards that run. Right on every sensible card and with every sensible value but for the three above. What is wrong is wrong with oxides of a metre,
  1e-9 for a mobility, junction potentials of 1e-12 V and their like, where a value's or a partial's own rounding is what is seen.
- Marks that leave a slope out (`vera_nodiff`) stand in four files: those three, and nine in `bsim4va`, which 15,520 cards of the sweep hold right.

*What the suite could not see.* It held every partial beside the largest of the model, conductances and capacitances together: a capacitance of 1e-15 F could be anything beside a conductance
of 1e-3 S. So `hfet1`'s, wrong by twice its size, passed. Each is now held beside its own row and plane. `hfet2`'s drain current leaves the list of gaps: its partial is right. In deep
subthreshold the file takes `ln(1 + x)` of an `x` near 1e-12, whose value stands still for a microvolt; a wide step shows the slope.

*Not covered.* The models the reader cannot name (HICUM, HiSIM, MEXTRAM, PSP104, JUNCAP200, MVSG, the CMC resistors) were held on their default card alone, by the suite. Pairs of parameters were not tried.

## Two faults of `bsim4va.va` found beside it (request 71)

Both against ngspice 47, `version=4.8.2`, a transistor of 1 um by 0.1 um, by small signal and by a slow ramp of the gate.
- **CF's default with TOXP given and TOXE not.** TOXE is then TOXP + DTOX, but the file has already taken CF from TOXE's own default. `TOXP=1.5e-9 DTOX=3e-10`: gate capacitance 5.701 fF for 5.724, 0.4% low.
  With CF written out both programs agree to six digits. ngspice fills CF in after TOXE (`b4temp.c`).
- **`DVT1=0`.** The subthreshold factor is then some 1e12, and the charges are nonsense in both programs. Where the body is far in reverse ngspice's small signal is a clean 5.25 fF and ours -88 fF; our charge, by the ramp,
  is right to its rounding. A partial made of terms that large and cancelling is the likely cause, not shown. `device_bsim4_output.sp` of the corpus has such a card.

## Branches of 0 V

`card-shorts` (`shorts.zig`) counts, per card, the unknown currents whose own row is a voltage between two nodes, or of one, and nothing else at 16 random points: two nodes that are one, or a node at ground. Without a deck it takes every model's default card.
VerA's generator finds all that a card decides since DECISIONS M16; what is left is the E, H and F sources and the ammeter, whose branch is their job. Of the 74 models in `models/` 58 are generated byte for byte as before. The other 16, each by the branches it can lose:

| Model | between two nodes | to ground |
|---|---|---|
| `bsimcmg` | di1-di2, d-di2, si-si1, s-si1 | q, n, t |
| `bsimbulk` | di-di1, d-di1 | none |
| `bsimsoi` | d-di, s-si | N1 |
| `asmesd`, `asmesd_dio` | none | tt, dt1, dt |
| `asmhemt` | none | trap1, nt, ntg |
| `bjt505`, `bjt505t` | none | nqs1, nqs2 |
| `bsimimg` | none | n, t |
| `diode_cmc` | none | charge_a, charge_k, depl_a |
| `hicumL0_v2p1p0`, `hicumL2_v320` | none | tnode |
| `hisimhv` | none | charge_A, charge_K, depl_A, qi, qb, qbd |
| `hisimsoi` | none | nqs_qb, nqs_qhs |
| `hisimsotb` | none | t, nqs_qhs, nqs_qi, nqs_qb |
| `mvsg_cmc_5.0.0` | none | dtrapin2, dtrapin3, gtrapin2, gtrapin3, tr1, tr, xt1, xt2, dt |

The thirteen without a branch between two nodes only gain the function that names the grounded ones: no line of what they compute is gone. The first three have the rows of the branches named here written anew.
