# Circuit simulation by hand

A teaching collection in two parts, worked on one shared circuit:

- **Formulations:** the different ways of *writing* a circuit's equations.
- **Analyses:** what is *done* with those equations (DC, transient, AC, noise, periodic steady state, …), and what each analysis needs from the formulation underneath.

Every file has the math at by-hand level, how the five custom device models are represented, a numerical walk-through, strengths and weaknesses, and a complexity section for CPU and then GPU.

## Start here

1. [`00-shared-example.md`](00-shared-example.md): the circuit, the five custom models (resistor, nonlinear capacitor, lossy inductor, square-law MOSFET, Ebers–Moll BJT), the reference operating point, and the vocabulary used everywhere.
2. [`formulations/03-charge-flux-mna-hub.md`](formulations/03-charge-flux-mna-hub.md): the hub. Almost every analysis is a few lines on top of this form.
3. Then any file, in any order.

## Formulations

| File | Technique | One-line summary |
|---|---|---|
| [F01](formulations/01-nodal-analysis.md) | Nodal analysis | KCL per node, node voltages as unknowns. Smallest system. |
| [F02](formulations/02-modified-nodal-analysis.md) | Modified nodal analysis | adds branch currents for sources and inductors. The SPICE standard. |
| [F03](formulations/03-charge-flux-mna-hub.md) | Charge/flux MNA (f/q split) | devices return currents *and* charges; conserves charge; enables everything else. |
| [F04](formulations/04-sparse-tableau.md) | Sparse tableau | every current, voltage and node as an unknown; any element allowed. |
| [F05](formulations/05-loop-cutset-hybrid-and-index.md) | Loop, cutset, hybrid; DAE index | loop currents and KVL; how the choice of unknowns changes the index. |
| [F06](formulations/06-mona-magnetic-oriented-nodal.md) | MONA | magnetic node potentials and charges; index one lower than MNA. Research. |
| [F07](formulations/07-acausal-equation-based-dae.md) | Acausal equation-based DAE | symbolic sorting, tearing and index reduction before simulation. |
| [F08](formulations/08-state-space-k-method-dk.md) | State-space, K-method, nodal DK | precomputed matrices; one small nonlinear solve per sample. |
| [F09](formulations/09-wave-digital-filters.md) | Wave digital filters, SIM, WD Newton | wave variables, adaptor trees, no global matrix. |
| [F10](formulations/10-port-hamiltonian.md) | Port-Hamiltonian | energy-based; exact discrete power balance. |
| [F11](formulations/11-complementarity-lcp-nonsmooth.md) | Complementarity (LCP) | ideal diodes and switches without event detection. |
| [F12](formulations/12-explicit-and-other-formulations.md) | LIM, TLM, symbolic/nullor, compiled | explicit leapfrog, stub models, formulas instead of numbers. |

## Analyses

| File | Analysis | Walk-through highlights |
|---|---|---|
| [A01](analyses/01-dc-operating-point.md) | DC operating point | Newton from zero: 18 iterations plain, 11 with junction limiting; gmin and source stepping. |
| [A02](analyses/02-dc-sweep-and-transfer-function.md) | DC sweep, .TF | transfer curve through three MOSFET regions; gain and output resistance from one factorisation. |
| [A03](analyses/03-transient.md) | Transient | backward Euler, trapezoidal, Gear-2 side by side; error-based step control. |
| [A04](analyses/04-ac-polezero-sparameters.md) | AC, pole-zero, S-parameters | closed-form and matrix solutions agree; why H-parameters fail for a FET input. |
| [A05](analyses/05-noise-and-sensitivity-adjoint.md) | Noise and sensitivity | one transposed solve gives every noise contribution and every parameter sensitivity. |
| [A06](analyses/06-loop-gain-stability.md) | Loop gain (Tian) | two injections, derived and checked at two probe points; 31° phase margin. |
| [A07](analyses/07-harmonic-balance.md) | Harmonic balance, Volterra | a diode with three harmonics by hand; fast and slow convergence on the same circuit. |
| [A08](analyses/08-shooting-pss-and-oscillators.md) | Shooting, oscillators, phase noise | 2×2 shooting-Newton by hand; unknown period; PPV and a Lorentzian. |
| [A09](analyses/09-periodic-small-signal-pac-pnoise.md) | PAC, PXF, PNOISE | conversion gains matched against a two-tone transient to five digits. |
| [A10](analyses/10-mpde-envelope.md) | Multi-time / envelope | 142 Newton iterations instead of 75,562. |
| [A11](analyses/11-relaxation-and-event-driven.md) | Relaxation, event-driven | a good and a bad partition; 80% of device evaluations bypassed. |
| [A12](analyses/12-exponential-integrators-and-mor.md) | Exponential integrators, MOR | larger steps without Newton; moments, Padé, and a projection that fails instructively. |
| [A13](analyses/13-statistical-monte-carlo-pce.md) | Monte Carlo, mismatch, PCE | nine solves reproduce twenty thousand. |

## Complexity and references

- [`complexity/01-cpu-and-gpu-complexity.md`](complexity/01-cpu-and-gpu-complexity.md): all space and time costs side by side, CPU first, then GPU.
- [`REFERENCES.md`](REFERENCES.md): primary papers and open-source tools, with a mark showing which details were verified.

## Which analysis works on which formulation

**N** native · **E** possible with extra work · **X** not practical.

| Analysis | NA | MNA | f/q MNA | Tableau | Loop/hybrid | Acausal | State-space/DK | WDF | pH |
|---|---|---|---|---|---|---|---|---|---|
| DC operating point | N (no floating V sources) | N | N | N | N | E (initialisation) | E (run to rest) | E (wave iteration) | E (equilibrium) |
| Transient | N | N | N (conserves charge) | N | N | N | N (fixed step) | N (fixed step) | N (discrete gradient) |
| AC, .TF | N | N | N | N | N | E (linearise) | E (discrete-time, warped) | E (discrete-time only) | E |
| Pole-zero | N | N | N | N | N | E | E | X | E |
| Noise | E (needs noise stamps) | N | N | N | E | X | X | X | X |
| Sensitivity | N | N | N | N | E | N (autodiff) | E (autodiff) | E (autodiff) | E |
| Loop gain | E | N | N | N | N | E | X | X | X |
| Volterra distortion | E | N | N | N | E | X | X | X | X |
| Harmonic balance | E | E (needs $q$) | N | E | E | X | X | X | X |
| Shooting PSS | E | N | N | E | E | E (boundary-value solver) | E | E | E |
| PAC, PNOISE | X | E (needs $q$) | N | E | X | X | X | X | X |
| MPDE / envelope | X | E (needs $q$) | N | E | X | X | X | X | X |
| Monte Carlo | N | N | N | N | N | N | N | N | N |
| Intrusive PCE | E | N | N | N | E | E | X | X | X |
| MOR (projection) | N (RC) | N | N (linear part) | E | E | X | E (balanced truncation) | X | N (structure-preserving) |
| Real-time audio | X | E (as the source of DK matrices) | X | X | X | X | N | N | N |
| Ideal switches | X | E (smoothed) | E | E | E | E (events) | E (one matrix set per state) | E | E |

The pattern: analyses that linearise, or that work on a periodic orbit, need the pair $(G, C)$ per device and often noise definitions. Only the MNA family exposes these. The real-time formulations trade them away for speed.

## Maturity labels

Treat the following as experimental, research-only or third-party as of late 2026:

- ngspice periodic steady state (`pss`): experimental, autonomous circuits only. ngspice pole-zero: documented by its developers as not free of bugs.
- VACASK harmonic-balance small-signal analyses: on the roadmap; check the upstream repository.
- Qucs harmonic balance: completeness uncertain.
- QUCS-COPEN phase-noise module: preprints only; strong claims are the authors' own.
- CedarSim: inactive; Cadnip.jl is the maintained successor with an MNA backend.
- MONA, hybrid index-minimising partitions, LCP for general circuits, GPU sparse LU: research.

## How the numbers were produced, and their limits

- Every numerical walk-through was computed with Python scripts (in `scripts/`) and copied into the text. Independent routes were compared wherever possible: nodal, MNA, tableau and loop analysis reach the same operating point; trapezoidal MNA, the K-method and the WDF agree to $10^{-15}$; harmonic balance, shooting and long transient runs agree; PAC matches a two-tone transient; adjoint sensitivities match finite differences; the two-injection loop gain matches its definition.
- **Not verified by an independent method:** the PNOISE figure in A09 (checked only against the no-pump limit and for convergence).
- **Not run:** the Verilog-A and Modelica listings were not compiled. No TLM simulation was run (F12 argues by equivalence). The MONA step in F06 is argued by equivalence with MNA.
- **No GPU was available.** All GPU statements are analysis plus results reported in the cited papers, which are their authors' own measurements.
- The transistor models are static. Adding device charges would add states and change the numbers, not the methods.
- References marked † in `REFERENCES.md` were cited from memory and should be checked before reuse.

## Layout

```
README.md
00-shared-example.md
REFERENCES.md
formulations/   01 … 12
analyses/       01 … 13
complexity/     01-cpu-and-gpu-complexity.md
scripts/        the Python used to compute every number (working code, not polished)
```
