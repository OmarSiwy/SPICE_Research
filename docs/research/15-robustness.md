# 15. Robustness: circuits we stop on, and answers that are wrong

Researched 23 December 2026, after 72 analyses of user circuits: ours stops on 8 where another program finishes, and calls 8 wrong answers complete;
ngspice finishes 7 of the first and is right on all of the second ([rivals](../../research/rivals/README.md)).

## The answer

1. **Most of it is no weakness of Newton.** The usual cures (better starts, gmin, more iterations, a tighter `reltol`) change none of the stops. The models or the engine's bookkeeping hand Newton something
   inconsistent, and no iteration survives that. Berkeley found the same when SPICE2 became SPICE3: repairs of models and of bypass "fixed numerous timestep too small errors" (Quarles, 3.2).
2. **The stops on MOS levels 2 and 3 have one cause, proven here: the gate charge.** Their capacitances (Meyer) are no derivative of a charge. ngspice adds the charge up from the last accepted point,
   `q += mean(C) dv`. We stage `C(v) v`, whose error does not shrink with the step but whose current grows as one over it.
3. **It was known and not enforced.** Request 28 and DECISIONS M6 say since the models came in that such charges are mapped for the operating point only. Transients and AC ran them all the same.
   *A limit that is written down and not refused by name is a wrong answer waiting.*
   Mended on 24 December 2026 (DECISIONS M6); what walks no path is refused by name.
4. **Four models of some fifty are tested.** `zig build test` builds `bsim4va`, `diode`, `mos1` and `psp103`. The first run of our own model tests on all of them failed.
5. **An answer needs both of Newton's conditions**: a small update and balanced currents. SPICE and its heirs test the first alone, which ends in "false convergence" (Kundert, 2.2.2). That was our -330 kV.

## What was measured

**Partials against differences**, 256 random points a model, all models that build (`tests/models.zig`, 1 s):

| | Models |
|---|---|
| Every partial right | 49 of 55 kinds (seven of them kernels of `bsim4va`) |
| Charge partials wrong on 55 of 256 points, by up to 2.8 times the largest | `mos2`, `mos3`, `mos9` |
| Charge partials wrong on 27 | `mesa`, up to 24 times |
| Conductances wrong on 22 and on 1 | `hfet2` (8e-4), `l_utsoi` (1e-6) |

`mos1` and `mos6` have the same construction and pass only because their default card has no oxide: a test with default cards sees no gate charge there.

**The gate charge taken out** (branch `meyer-off`; a trial, not a repair), level 2 and 3 circuits, main 6c8c5d54:

| Circuit | As it is | Without Meyer's charge |
|---|---|---|
| `nand` (level 2) | stops at 50 of 100 ns | finishes |
| `add20` (level 2) | stops at 80 of 160 ns | finishes |
| `slowlatch` (level 3) | stops at 10 of 50 ns | finishes |
| `jge` (level 3) | stops at 43 of 200 ns | finishes |

`mux8`, stopped by the older core of the rivals' table, finishes on main both ways. `sqrt` ends in a segmentation fault of all three, a fault of its own.

**The charge added up inside the model** (branch `meyer-state`, `$prev`): `jge` finishes, `nand`, `add20`, `slowlatch` and `ab_integ` do not. The likely reason, not yet shown: the model's own sum and
the integrator's history are two books of one charge. They differ by what the last update moved, and that difference over the step is a current that grows as the step shrinks.

## The repair, proposed (settled on 24 December 2026: not needed)

The two books were one. The trial's own sum ran a whole step late (`$prev` of a variable not yet assigned), by 7.6e-13 C after the first step of `add20`; with that mended they are equal to the bit at every one of 6,468 accepted points of five circuits. A second fault
stopped four of them still: `cgd` jumped at threshold in levels 2 and 3, by an omission of ours (DECISIONS M6). Nothing in the engine's history had to change.


One book: when a step is accepted and a device commits its state, the history of its charges is shifted by the difference between the charge it now reports at that point and the one on record. Divided
differences and the step's error bound do not see a shift, so nothing else changes, and any model with memory gains, not only Meyer's. Cost: one evaluation a step of batches with state, none of others. Until
it is in, a transient or AC analysis that meets such a charge is refused by name.

## How we keep it so

Since 24 December 2026 item 2 is a test: `zig build test-suites -Dmodels=all -Dtest-filter=models.test.` holds every model of the build (57 kinds) to differences of its own values, MOS1 and MOS6 with an oxide, and a device with a memory also at the point it remembers.
Two are named gaps (`known_partials`, `tests/models.zig`), and one that comes right fails the test until its name goes: `mesa` leaves the slope of its capacitances out, as ngspice does, and is exact at an accepted point; `hfet2` is off by some 1e-15 S beside a shunt of 1e-12 S.
`mos2`, `mos3` and `mos9` came right with the charge; `l_utsoi`'s one point of 256 (1.3e-6 for a bound of 1e-6) is not among the 64 taken. Beside it stand the charge that an accepted point must not move, and the gate's AC current by Meyer's closed form (levels 2 and 3).

1. **Refuse what is not right.** Whatever DECISIONS or REQUESTS call unmapped has a refusal and a test that sees it.
2. **Every model in the gate**: partials against differences with cards that switch each effect on; currents, conductances and capacitances against ngspice's own C model where it has one. The Compact
   Model Coalition holds suppliers to such tests, and its linter looks for hidden state in a model before any run.
3. **A corpus with three numbers** for every merge: wrong and called complete (must be 0), stopped where ngspice finishes, refused. The front end's 1,097 decks of ESpice's corpus, the coverage set and
   CircuitSim90 are at hand; as of tonight 440 of the 1,097 pass and 581 are refused.
4. **Both conditions of convergence**: the balance of currents (branch `current-balance`), 932 false ends of 20,000 bad starts without it, none with it.
5. **A sweep is a sequence**: pieces are joined only where both sides agree.

## Sources

- T. Quarles, *Analysis of Performance and Convergence Issues for Circuit Simulation*, UCB/ERL M89/42, 1989, chapter 3: [report](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1989/ERL-89-42.pdf). 3.2.2: Newton led astray by
  wrong partials; 3.2.2.2: a jump of Meyer's capacitance asks for the same charge in less time at every smaller step, until "timestep too small".
- K. Kundert, *The Designer's Guide to SPICE and Spectre*, chapter 2: [excerpt](https://designers-guide.org/analysis/dg-spice/ch2.pdf). The two conditions, false convergence, and a wrong Jacobian from "an error in the implementation of a model".
- M. Cirit, *The Meyer model revisited: why is charge not conserved?*: [abstract](https://scilit.com/publications/0cfed54aec859b6c472637f7ff69d4c3). The fault lies in the simulator's treatment, not in the model. Abstract alone read.
- K. Sakallah, Y. Yen, S. Greenberg on the same, IEEE TCAD 1990. Abstract alone read.
- CMC model testing: [Si2](https://si2.org/?p=7436), [PSP's use of it](https://www.cea.fr/cea-tech/leti/pspsupport/Pages/Bugs.aspx).
