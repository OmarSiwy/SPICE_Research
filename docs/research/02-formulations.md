# 02 Formulations

Which unknowns and which equations. Verdicts in depth: [02a formulations](verdicts/02a-formulations.md), [02b assembly and reductions](verdicts/02b-assembly-and-reductions.md). Runnable: [charge_conservation.py](examples/charge_conservation.py), [source_elimination.py](examples/source_elimination.py).

## The answer

1. **Charge and flux MNA is the one technique** ([cF03](verdicts/02a-formulations.md#cf03-charge-and-flux-mna-taken)): node voltages plus a few branch currents; every device returns `f`, `q`, `df/dx`, `dq/dx`; every analysis combines those four.
2. Inside it, **shrink the system by exact reductions**: known source nodes leave the matrix ([r5s-S3](verdicts/02b-assembly-and-reductions.md#r5s-s3-source-elimination-taken)), transistors stamp terminals only ([r5s-S2](verdicts/02b-assembly-and-reductions.md#r5s-s2-root-staging-taken)), linear elements are stamped once a step size ([br-planes](verdicts/02b-assembly-and-reductions.md#br-planes-two-value-planes-taken)), and operating points drop the capacitors ([dec-ST7](verdicts/02b-assembly-and-reductions.md#dec-st7-a-pattern-without-capacitors-where-nothing-needs-them-taken)).
3. **No other formulation shortens the chain of steps and iterations.** Tableau, loops, MONA and MNA write the same linear equations and give the same Newton iterates, so the owner's question, independence, does not revive them. Explicit forms make the chain longer.
4. **Three ideas inside the discarded formulations are worth re-judging**, since a window of steps makes the *solve* the sequential part: eliminate the linear network onto the devices' ports ([cF08](verdicts/02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge), [r5s-S7](verdicts/02a-formulations.md#r5s-s7-ladder-condensation-open)), carry only true states between steps ([cF05-hybrid](verdicts/02a-formulations.md#cf05-hybrid-hybrid-analysis-that-lowers-the-dae-index-discarded)), and sort the equations of a window in signal-flow order ([cF07](verdicts/02a-formulations.md#cf07-acausal-equations-sorted-before-simulation-taken), [r5w-order](verdicts/04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken)).

## What to do

**Equations.** `dq(x)/dt + f(x, t) = 0`. The solver forms:

| Analysis | Solved | Jacobian |
|---|---|---|
| DC | `f(x) = 0` | `G` |
| Transient | `w q(x) + history + f(x) = 0` | `w C + G`; `w = 1/h` backward Euler, `2/h` trapezoid, `3/2h` Gear-2 |
| AC, noise | `(G + jwC) X = B`, transposed for noise | complex |
| Harmonic balance | `f(x_n) + sum_m D_nm q(x_m) = b_n` | samples of `G`, `C` |
| Shooting | one period returns to its start | products of step Jacobians |

**Layout** ([build brief 4.2 Data](sources/lead/circuit-core-build-prompt.md#42-data), [DECISIONS T2](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T4](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2)).

- One pattern a topology, `G`'s joined with `C`'s; a second one without capacitors only for sessions that never need them.
- Two value planes: entries that change with the step size, and entries that change every iteration.
- Devices write staged values; each slot sums its own list in a fixed order ([r1-A13](verdicts/02b-assembly-and-reductions.md#r1-a13-pull-assembly-from-a-contribution-map-taken)). One worker equals many.
- Index sets for linear-only unknowns, mesh blocks, coupling capacitors, DC components ([br-classes](verdicts/02b-assembly-and-reductions.md#br-classes-circuit-classes-as-index-sets-taken)).

**Source elimination, with the three details that keep ngspice's iterations** ([r5 small S2 and S3](sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination)):

1. Drop the row and column of every node tied to ground by an ideal source. Read its voltage from the source table.
2. Keep testing the source's current: a sum over the rail's transistors plus its first-order change. Without it `tran_chain_100` takes 571 iterations, not 589.
3. On a step's first iterate the device sees the *predicted* source voltage and the linear step carries the rest. Publish the point last linearised at.

**Rules that bind.** No pre-summed matrix of skipped devices' conductances or capacitances ([DECISIONS O-BA](../DECISIONS.md#the-linear-solver-plan-step-4)). No refactor inside the zeroed pattern ([DECISIONS O-NV](../DECISIONS.md#the-linear-solver-plan-step-4)).

## What we measured

| Form | Unknowns | Factor work | Condition, scaled | Basis |
|---|---|---|---|---|
| Nodal, mesh and cells, 40 by 40 | 11,201 | 1 | 3.6e3 | counts, synthetic [r3 formulations 2.1 Same circuit](sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy) |
| Tableau, same | 83,299 | 4.7x | 2.9e6 | same |
| With inductance: nodal; MNA; tableau | 11,201; 17,655; 83,305 | 1; 1.20; 6.0 | 9.6e3; 2.8e4; 8.6e6 | same |
| One rail mesh: nodal; loops | 1,600; 3,145 | 1; 3.4 | 6.5e2; 1.9e5 | same |
| Bordered blocks, 16 to 256 | border 678 to 2,743 | 17x to 1,128x | | [r3 formulations 2.4 Tearing](sources/r3/formulations/REPORT.md#24-tearing-as-a-formulation-f3_direct_depthpy-tear-40x40) |
| Linear nodes eliminated onto ports, meshes | 11,201 to 6,401 | 1.15x | | same |
| The same on 99 equal RC ladders | 1,094 | solve and test 1.2 us; lane factor and solve 6.0 | | prototype [r5 small 3. Candidates](sources/r5/small/REPORT.md#3-candidates) |

| Behaviour | Number | Basis |
|---|---|---|
| Newton iterates, MNA against added unknowns | equal to 3.5e-10 | toy [r3 formulations 2.2 What changes](sources/r3/formulations/REPORT.md#22-what-changes-newton-f1b_monapy-part-3) |
| Junction written current-controlled, cold; collapsing | 10 against 18; 11 against 7 iterations | toy, same |
| MONA's index; its voltages | 2 to 1, 1 to 0; equal to 1.8e-15 V | toy [r3 formulations 2.3 MONA](sources/r3/formulations/REPORT.md#23-mona-tested-numerically-f1b_monapy-parts-1-and-2) |
| Charge from nowhere with `C dv` | 8 nC a cycle, 1.7% | toy [F03 3. Why charge](sources/collection/formulations/03-charge-flux-mna-hub.md#3-why-charge-and-not-capacitance-a-by-hand-demonstration) |
| Capacitor across a source, trapezoid | rings at twice the true current for ever | toy [F05 By-hand example](sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#by-hand-example-a-cv-loop) |
| Stamped values a transistor | 142 to 45; 6 with source elimination | prototype [r5 small S2 and S3](sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination) |
| Assembly, `tran_chain_100`; `tran_post_200` | 5.0 to 0.14; 13.5 to 0.3 ms a run | prototype, same |
| ngspice's restamping of extracted R and C | 21 to 29% of thin decks | ngspice [build brief 2.2](sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice) |

**Which analysis runs on which form.** The full matrix is in the [collection README](sources/collection/README.md#which-analysis-works-on-which-formulation). In short: DC and transient run on all; AC on the MNA family natively; noise, harmonic balance, periodic small-signal and envelope only where `G` and `C` exist per device, so MNA, or the tableau with work.

## Closed, and why

- [cF04](verdicts/02a-formulations.md#cf04-sparse-tableau-discarded) tableau: 5 times the factor, 800 times the condition number, same iterates. Costs more now that the factor is a larger share.
- [cF05-loop](verdicts/02a-formulations.md#cf05-loop-loop-and-cutset-analysis-discarded) loops and cutsets: denser, worse conditioned, devices must be inverted.
- [cF06](verdicts/02a-formulations.md#cf06-mona-magnetic-oriented-nodal-analysis-discarded) MONA: index claim true, answer and work the same, needs charge-controlled capacitors.
- [cF07-index](verdicts/02a-formulations.md#cf07-index-index-reduction-by-differentiating-equations-discarded) index reduction: one damping step cures what it cures.
- [cF08-table](verdicts/02a-formulations.md#cf08-table-tabulating-the-nonlinear-map-discarded) tabulated devices: 17 MB an output at SPICE's tolerance.
- [cF09](verdicts/02a-formulations.md#cf09-wave-digital-filters-discarded), [cF09-SIM](verdicts/02a-formulations.md#cf09-sim-wave-domain-iteration-with-adapted-port-resistances-discarded) wave variables: independent devices, but 5 to 63 dependent sweeps against 3 iterations, and the closest measured relative failed on 7 of 9 MOS circuits.
- [cF10](verdicts/02a-formulations.md#cf10-port-hamiltonian-form-discarded) port-Hamiltonian: structure, not cost; BSIM4 has no energy function.
- [cF12-LIM](verdicts/02a-formulations.md#cf12-lim-latency-insertion-discarded), [cF12-TLM](verdicts/02a-formulations.md#cf12-tlm-transmission-line-stubs-discarded) explicit and line-stub forms: 4,000 dependent steps where today's run has 589 iterations; stubs equal the trapezoid.
- [cF12-sym](verdicts/02a-formulations.md#cf12-sym-symbolic-analysis-and-nullors-discarded) symbolic: small linear circuits only.
- [r3-tear](verdicts/02a-formulations.md#r3-tear-flat-tearing-bordered-block-diagonal-discarded), [r3-port](verdicts/02b-assembly-and-reductions.md#r3-port-port-reduction-as-a-formulation-discarded), [r3-product](verdicts/02b-assembly-and-reductions.md#r3-product-one-product-replacements-of-a-triangular-solve-taken-on-a-card-as-a-kept-polynomial-counted-not-timed), [r3-F3](verdicts/02b-assembly-and-reductions.md#r3-f3-all-product-torn-preconditioner-discarded): tearing, port reduction and product-shaped solves on meshes.

**Does independence change any of these verdicts?** For equivalent rewritings, no: same iterates, same chain. For LIM, WDF and relaxation-like forms, they buy independence *inside* a step, which threads already provide, and pay with more dependent sweeps or steps. The exception is anything that shortens the solve or shrinks what one step hands to the next.

## Open

| Idea | Why it was closed or left | Cheapest test |
|---|---|---|
| [cF08](verdicts/02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge) ports only | 1.15x on a mesh; opposite on ladders; about 4 of 5 unknowns of `tran_post_200` are wires | flops of a condensed sweep on irregular wires; under 2x kills it |
| [cF05-hybrid](verdicts/02a-formulations.md#cf05-hybrid-hybrid-analysis-that-lowers-the-dae-index-discarded) true states | rejected with loops, on one mesh | rank of `C` against unknowns on every case |
| [cF07](verdicts/02a-formulations.md#cf07-acausal-equations-sorted-before-simulation-taken) sorting a window | whole toolchain rejected by argument | with [r5w-order](verdicts/04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken) |
| [r2-B8](verdicts/02b-assembly-and-reductions.md#r2-b8-charge-change-since-the-last-accepted-point-open) charge differences | accuracy, not speed; never run on a deck | nanocoulombs at picosecond steps |
| [r3-F4](verdicts/07-large-and-post-layout.md#f4-nodal-companion-form-inside-an-inductive-mesh-open) companions in inductive meshes | no such deck | a package with mutual inductance |
| [r4-Y4](verdicts/02a-formulations.md#r4-y4-structural-index-check-at-build-time-open) index check at build | toy circuits only | the 13 cases plus controlled sources |
| [cF11](verdicts/02a-formulations.md#cf11-complementarity-discarded) ideal switches | no converter among the cases | a 2 MHz buck |

**Contradiction, settled by structure:** "port elimination costs 1.15x" ([r3 formulations 2.4 Tearing](sources/r3/formulations/REPORT.md#24-tearing-as-a-formulation-f3_direct_depthpy-tear-40x40)) and "condensation gives 1.2 us for 6.0" ([r5 small 3. Candidates](sources/r5/small/REPORT.md#3-candidates)) are both right. The first circuit's meshes touch devices everywhere; the second's wires do not. Decide by the share of linear-only unknowns.

**Not tried:** floating sources and current-controlled elements under source elimination ([r5 small S2 and S3](sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination)).

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| The technique, both planes, union pattern | `src/device/technique/charge_flux_mna.zig` | built |
| Pull maps | `src/base/core/pattern.zig`, `src/device/kernel/pull.zig` | built |
| Classes | `src/base/core/classes.zig` | built |
| Root staging, source elimination | PLAN step 2 | planned |
| Pattern without capacitors | branch `start` | building |
| Condensation, state set | none | not in the plan |

## References

- Ho, Ruehli, Brennan 1975, IEEE TCAS 22(6):504-509: MNA ([F02 8. Where](sources/collection/formulations/02-modified-nodal-analysis.md#8-where-to-see-it)). Index record confirmed, text not read.
- Hachtel, Brayton, Gustavson 1971, IEEE TCT 18(1):101-113: tableau. Not read.
- Shashkov, Cortes Garcia, Egger, MONA, [arXiv 2108.05143](https://arxiv.org/abs/2108.05143): introduction read ([r3 formulations Sources](sources/r3/formulations/REPORT.md#sources)).
- Takamatsu, Iwata 2010, hybrid index; Estévez Schwarz, Tischendorf 2000, MNA's index rule: cited by [F05 8. Where](sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#8-where-to-see-it); not read in the rounds.
- Chen et al., INDUCTWISE, ICCAD 2002: positive definite nodal form with inductance (read, [r3 formulations F4. Nodal-companion](sources/r3/formulations/REPORT.md#f4-nodal-companion-reluctance-form-inside-the-mesh-block)).
- Ward, Dutton 1978, charge-based MOS models: from memory in the collection.
