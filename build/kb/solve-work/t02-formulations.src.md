# 02 Formulations

Which unknowns and which equations. Verdicts in depth: [02a formulations](verdicts/02a-formulations.md), [02b assembly and reductions](verdicts/02b-assembly-and-reductions.md). Runnable: [charge_conservation.py](examples/charge_conservation.py), [source_elimination.py](examples/source_elimination.py).

## The answer

1. **Charge and flux MNA is the one technique** (<<cF03>>): node voltages plus a few branch currents; every device returns `f`, `q`, `df/dx`, `dq/dx`; every analysis combines those four.
2. Inside it, **shrink the system by exact reductions**: known source nodes leave the matrix (<<r5s-S3>>), transistors stamp terminals only (<<r5s-S2>>), linear elements are stamped once a step size (<<br-planes>>), and operating points drop the capacitors (<<dec-ST7>>).
3. **No other formulation shortens the chain of steps and iterations.** Tableau, loops, MONA and MNA write the same linear equations and give the same Newton iterates, so the owner's question, independence, does not revive them. Explicit forms make the chain longer.
4. **Three ideas inside the discarded formulations are worth re-judging**, since a window of steps makes the *solve* the sequential part: eliminate the linear network onto the devices' ports (<<cF08>>, <<r5s-S7>>), carry only true states between steps (<<cF05-hybrid>>), and sort the equations of a window in signal-flow order (<<cF07>>, <<r5w-order>>).

## What to do

**Equations.** `dq(x)/dt + f(x, t) = 0`. The solver forms:

| Analysis | Solved | Jacobian |
|---|---|---|
| DC | `f(x) = 0` | `G` |
| Transient | `w q(x) + history + f(x) = 0` | `w C + G`; `w = 1/h` backward Euler, `2/h` trapezoid, `3/2h` Gear-2 |
| AC, noise | `(G + jwC) X = B`, transposed for noise | complex |
| Harmonic balance | `f(x_n) + sum_m D_nm q(x_m) = b_n` | samples of `G`, `C` |
| Shooting | one period returns to its start | products of step Jacobians |

**Layout** ({br:4.2 Data}, {dec:T2}, {dec:T4}).

- One pattern a topology, `G`'s joined with `C`'s; a second one without capacitors only for sessions that never need them.
- Two value planes: entries that change with the step size, and entries that change every iteration.
- Devices write staged values; each slot sums its own list in a fixed order (<<r1-A13>>). One worker equals many.
- Index sets for linear-only unknowns, mesh blocks, coupling capacitors, DC components (<<br-classes>>).

**Source elimination, with the three details that keep ngspice's iterations** ({sm:S2 and S3}):

1. Drop the row and column of every node tied to ground by an ideal source. Read its voltage from the source table.
2. Keep testing the source's current: a sum over the rail's transistors plus its first-order change. Without it `tran_chain_100` takes 571 iterations, not 589.
3. On a step's first iterate the device sees the *predicted* source voltage and the linear step carries the rest. Publish the point last linearised at.

**Rules that bind.** No pre-summed matrix of skipped devices' conductances or capacitances ({dec:O-BA}). No refactor inside the zeroed pattern ({dec:O-NV}).

## What we measured

| Form | Unknowns | Factor work | Condition, scaled | Basis |
|---|---|---|---|---|
| Nodal, mesh and cells, 40 by 40 | 11,201 | 1 | 3.6e3 | counts, synthetic {fo:2.1 Same circuit} |
| Tableau, same | 83,299 | 4.7x | 2.9e6 | same |
| With inductance: nodal; MNA; tableau | 11,201; 17,655; 83,305 | 1; 1.20; 6.0 | 9.6e3; 2.8e4; 8.6e6 | same |
| One rail mesh: nodal; loops | 1,600; 3,145 | 1; 3.4 | 6.5e2; 1.9e5 | same |
| Bordered blocks, 16 to 256 | border 678 to 2,743 | 17x to 1,128x | | {fo:2.4 Tearing} |
| Linear nodes eliminated onto ports, meshes | 11,201 to 6,401 | 1.15x | | same |
| The same on 99 equal RC ladders | 1,094 | solve and test 1.2 us; lane factor and solve 6.0 | | prototype {sm:3. Candidates} |

| Behaviour | Number | Basis |
|---|---|---|
| Newton iterates, MNA against added unknowns | equal to 3.5e-10 | toy {fo:2.2 What changes} |
| Junction written current-controlled, cold; collapsing | 10 against 18; 11 against 7 iterations | toy, same |
| MONA's index; its voltages | 2 to 1, 1 to 0; equal to 1.8e-15 V | toy {fo:2.3 MONA} |
| Charge from nowhere with `C dv` | 8 nC a cycle, 1.7% | toy {F03:3. Why charge} |
| Capacitor across a source, trapezoid | rings at twice the true current for ever | toy {F05:By-hand example} |
| Stamped values a transistor | 142 to 45; 6 with source elimination | prototype {sm:S2 and S3} |
| Assembly, `tran_chain_100`; `tran_post_200` | 5.0 to 0.14; 13.5 to 0.3 ms a run | prototype, same |
| ngspice's restamping of extracted R and C | 21 to 29% of thin decks | ngspice {br:2.2} |

**Which analysis runs on which form.** The full matrix is in the {cr:Which analysis works|collection README}. In short: DC and transient run on all; AC on the MNA family natively; noise, harmonic balance, periodic small-signal and envelope only where `G` and `C` exist per device, so MNA, or the tableau with work.

## Closed, and why

- <<cF04>> tableau: 5 times the factor, 800 times the condition number, same iterates. Costs more now that the factor is a larger share.
- <<cF05-loop>> loops and cutsets: denser, worse conditioned, devices must be inverted.
- <<cF06>> MONA: index claim true, answer and work the same, needs charge-controlled capacitors.
- <<cF07-index>> index reduction: one damping step cures what it cures.
- <<cF08-table>> tabulated devices: 17 MB an output at SPICE's tolerance.
- <<cF09>>, <<cF09-SIM>> wave variables: independent devices, but 5 to 63 dependent sweeps against 3 iterations, and the closest measured relative failed on 7 of 9 MOS circuits.
- <<cF10>> port-Hamiltonian: structure, not cost; BSIM4 has no energy function.
- <<cF12-LIM>>, <<cF12-TLM>> explicit and line-stub forms: 4,000 dependent steps where today's run has 589 iterations; stubs equal the trapezoid.
- <<cF12-sym>> symbolic: small linear circuits only.
- <<r3-tear>>, <<r3-port>>, <<r3-product>>, <<r3-F3>>: tearing, port reduction and product-shaped solves on meshes.

**Does independence change any of these verdicts?** For equivalent rewritings, no: same iterates, same chain. For LIM, WDF and relaxation-like forms, they buy independence *inside* a step, which threads already provide, and pay with more dependent sweeps or steps. The exception is anything that shortens the solve or shrinks what one step hands to the next.

## Open

| Idea | Why it was closed or left | Cheapest test |
|---|---|---|
| <<cF08>> ports only | 1.15x on a mesh; opposite on ladders; about 4 of 5 unknowns of `tran_post_200` are wires | flops of a condensed sweep on irregular wires; under 2x kills it |
| <<cF05-hybrid>> true states | rejected with loops, on one mesh | rank of `C` against unknowns on every case |
| <<cF07>> sorting a window | whole toolchain rejected by argument | with <<r5w-order>> |
| <<r2-B8>> charge differences | accuracy, not speed; never run on a deck | nanocoulombs at picosecond steps |
| <<r3-F4>> companions in inductive meshes | no such deck | a package with mutual inductance |
| <<r4-Y4>> index check at build | toy circuits only | the 13 cases plus controlled sources |
| <<cF11>> ideal switches | no converter among the cases | a 2 MHz buck |

**Contradiction, settled by structure:** "port elimination costs 1.15x" ({fo:2.4 Tearing}) and "condensation gives 1.2 us for 6.0" ({sm:3. Candidates}) are both right. The first circuit's meshes touch devices everywhere; the second's wires do not. Decide by the share of linear-only unknowns.

**Not tried:** floating sources and current-controlled elements under source elimination ({sm:S2 and S3}).

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| The technique, both planes, union pattern | `src/technique/charge_flux_mna.zig` | built |
| Pull maps | `src/core/pattern.zig`, `src/kernel/pull.zig` | built |
| Classes | `src/core/classes.zig` | built |
| Root staging, source elimination | PLAN step 2 | planned |
| Pattern without capacitors | branch `start` | building |
| Condensation, state set | none | not in the plan |

## References

- Ho, Ruehli, Brennan 1975, IEEE TCAS 22(6):504-509: MNA ({F02:8. Where}). Index record confirmed, text not read.
- Hachtel, Brayton, Gustavson 1971, IEEE TCT 18(1):101-113: tableau. Not read.
- Shashkov, Cortes Garcia, Egger, MONA, [arXiv 2108.05143](https://arxiv.org/abs/2108.05143): introduction read ({fo:Sources}).
- Takamatsu, Iwata 2010, hybrid index; Estévez Schwarz, Tischendorf 2000, MNA's index rule: cited by {F05:8. Where}; not read in the rounds.
- Chen et al., INDUCTWISE, ICCAD 2002: positive definite nodal form with inductance (read, {fo:F4. Nodal-companion}).
- Ward, Dutton 1978, charge-based MOS models: from memory in the collection.
