# Coupled coils and lines: how they would go into the core

24 December 2026. A plan, nothing built. The order the lead took: K, then T, then O on T's table; they come after the RF cards and Monte
Carlo. None of them changes `src/device/contract.zig`. Counts of lines are estimates. Of the 1,097 decks of our corpus the reader refuses 4 for
K, 6 for T, 14 for O, and 10 each for Y and P, older lossy and coupled lines that could follow O.

## K, any number of coupled coils

- **Form.** `models/kinduc.va` exists and compiles. It is one instance a pair, so a whole inductance matrix is its pairs. Its two terminals are the
  coils' currents, so a terminal of a batch must be able to name a current as well as a node (`Batch.terminals` holds node numbers; a node's
  unknown has its number, a coil's current comes after them).
- **Matrix.** The partials are constant, so they are stamped once a step size (DECISIONS SO12), and a circuit with no nonlinear device stays linear.
- **Step rule.** ngspice tests a coil's whole flux: `ind/indtrunc.c:24` is `CKTterr(here->INDflux, ckt, timeStep)`, and `indload.c:64` to `:77` has added
  `MUTfactor` times the other coil's current to that same `INDflux`, for both coils. The coupling has no test of its own (`indinit.c:109`,
  `.DEVtrunc = NULL`).
  So `ruleOf` cannot say it: it chooses among the charges of one model, and the sum here crosses two batches. Our list is nearly
  there: a `Partial` of `step_charges.zig` already adds a partial times an unknown into a charge by number, but for instance `i` that is charge
  `first + i`, and a coupling's coil is any. K needs a table of its own: for each side of each pair the charge it adds to, the partial and the
  current it reads, sorted by charge, since workers take the charges in stretches. K's own rule is then "none".
- **Held factor.** It refuses such a circuit today (HF13: a current whose row reads another current). A group of coils can leave the matrix exactly,
  through the inverse of its `w L`: cheap for a few coils, dense for a package of hundreds ([F4](../../docs/research/verdicts/07-large-and-post-layout.md)).
- **Replay.** No effect: nothing of it is evaluated.
- **Size.** About 100 lines in the core, 150 for the held factor, 60 in the reader. The ABI stays.
- **Refuse or warn** as ngspice: it factors each group's matrix (`muttemp.c`, `cholesky`) and warns where it is not positive definite.
- **Oracle.** Two equal coils fall into modes of `L + M` and `L - M`, each with a closed form; ngspice 47.

## T, a line without loss

- **Form.** A table in the core beside the voltage sources, not `models/tline.va`, whose `absdelay` the ABI cannot map. Each end is
  `v1 - Z0 i1 = E(t)`, and `E` is `v2 + Z0 i2` of the other end one delay earlier. It keeps two numbers an accepted point.
- **Corners.** A corner that reaches one end arrives at the other one delay later, and goes back and forth from there. The list of corners is made
  before the run today (`events.breakpoints.gather`).
  *What landing on an event already gives* (`integrate/clock.zig`): half of it. A lane has one time it is `aimed` at; `propose` ends the step on it bit for
  bit, before the next breakpoint, and `verdict` starts again at order 1 behind it, as behind a corner. Missing is the other half:
  room for more than one such time (each line has several corners under way), times that lie further ahead than the present step, and `afterLanding`
  asking for the gap to the next of them and not to the next breakpoint of the list alone. So `aimed` becomes the first of a short sorted list a lane, filled when a step is accepted.
- **Who else is served.** `S` and `W` turn at a time that is found inside a step, which `aimed` does today; they need no list. A list serves whatever knows ahead
  when something will happen: lines, a controlled source with a delay, a digital gate's output after its delay.
- **Step.** At most the delay, or the wave would be read past the last accepted point. ngspice extrapolates there.
- **Held factor.** Each end becomes a conductance `1/Z0`, and within a step the two ends no longer touch, so a circuit falls into pieces at its lines.
  At rest they do touch (the line is a wire), so the held factor must be given the transient's pattern and not the operating point's.
- **Replay.** No effect. A window of steps is refused at first.
- **AC** needs `exp(-j w Td)` at each frequency, which `G + j w C` cannot hold: four entries a line. `pz`, `pss`, `pac` and `pnoise` are refused by name.
- **Size.** About 450 lines. **Oracle.** The staircase of reflections between two resistors, exact; the line's two-port matrix for AC; ngspice 47.

## O, a line with loss

- **Form.** T's table, and beside it sums of exponentials for the line's admittance and for what a wave loses on its way, fitted once a model. Each term moves on
  by one product a step, so a step costs the same however long the run is.
- **Cost.** On an RC line the campaign's prototype took 59 ns a line and step, against 1,230 for the plain sum at 1,000 points, 5.8e-6 from it
  ([es-ltra](../../docs/research/verdicts/04a-steps-and-skipping.md)).
- **Held factor, replay.** As T. **Size.** About 450 lines on top of T.
- **Oracle.** Numerical inversion of the exact solution in Laplace's plane; ngspice's LTRA.
- **Risk.** The fit for lines with an inductance: only the RC line has been tried.
