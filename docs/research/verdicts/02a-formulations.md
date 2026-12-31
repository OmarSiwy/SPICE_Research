# Verdicts: formulations (which unknowns, which equations)

Topic file: [02-formulations.md](../02-formulations.md). Two questions are asked of every formulation. First, does it cost less work? Round 3 answered that, for one core, with counts. Second, **does it make anything independent that was not?** Nobody asked that before the owner did in round 5. An equivalent rewriting of the same linear equations gives the same Newton iterates, so it cannot shorten the chain of steps and iterations. Only a formulation that changes what is implicit can.

### cF03 Charge and flux MNA: TAKEN

- **What it is.** Unknowns are node voltages and the currents of branches that need one; every device returns f, q, df/dx and dq/dx, and every analysis combines those four. DC solves `f = 0`; a step solves `w q + history + f = 0` with Jacobian `w C + G`; AC solves `(G + jwC) X = B`; harmonic balance and shooting use the same `G(t)`, `C(t)`. The device never sees the time step.
- **Reasoning.** Three reasons, in order. (1) Charge is conserved by construction: returning a capacitance instead creates 8 nC from nothing over one 0-4-0 V cycle of a 100 nF capacitor. (2) It is the only form that serves all analyses natively (the matrix in [collection README Which analysis works](../sources/collection/README.md#which-analysis-works-on-which-formulation)). (3) Nothing measured beats it: the tableau costs 4.7 to 6.0 times the factor work, loops 3.4, MONA buys no speed.
- **Assumed; does it still hold?** The reasons are structural and hold at any cost. What was judged on one core's arithmetic is only the comparison with its rivals, below.
- **Lesson.** It is the hub because the device contract is formulation-free: a technique maps device rows into its own unknowns, so another formulation can be tried without touching a model.
- **Improve or reopen.** A formulation that cuts the unknowns coupling one time step to the next would beat it inside a window; see [cF08](02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge).
- **Evidence.** measured (toy circuit, synthetic matrices), built and matched to ngspice's grid in the core. [F03 3. Why charge](../sources/collection/formulations/03-charge-flux-mna-hub.md#3-why-charge-and-not-capacitance-a-by-hand-demonstration); [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy); [build brief 2.1](../sources/lead/circuit-core-build-prompt.md#21-the-formulation-and-analysis-collection-circuit-sim-by-hand); [DECISIONS T2](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/device/technique/charge_flux_mna.zig`; example `charge_conservation.py`.

### cF01 Nodal analysis: OPEN: re-judge

**2026-12-22, campaign, both paths.** On the CPU: taken as a reduction, not as the formulation: known source voltages leave the matrix (r5s-S3), and 17% less factor work with inductance eliminated (counted); floating sources and noise keep MNA around it. On a card: taken there the same way: the card's loop holds node voltages only, 5,222 unknowns for the 5,232 nodes of logic_10k, and no branch current. Decks with floating sources need MNA rows, which its blocks do not have yet.

- **What it is.** Node voltages only; a known source voltage moves to the right-hand side; an inductor becomes a conductance once time is discretised.
- **Reasoning.** As a global formulation it cannot take floating ideal sources or current-controlled elements, and noise and periodic analyses need more. As a **reduction inside** MNA it is what source elimination does (taken, [r5s-S3](02b-assembly-and-reductions.md#r5s-s3-source-elimination-taken)), and for inductive meshes what the companion form does ([r3-F4](07-large-and-post-layout.md#f4-nodal-companion-form-inside-an-inductive-mesh-open)).
- **Assumed; does it still hold?** The scope argument holds. The counts favour it: 37% fewer unknowns and 17% less work than MNA on an extraction with inductance, and no zero pivots.
- **Improve or reopen.** After source elimination, count how many branch unknowns remain on real decks. If more than 5% of rows, eliminate inductors to companions block by block.
- **Evidence.** measured counts; scope argued. [F01 6. Strengths](../sources/collection/formulations/01-nodal-analysis.md#6-strengths-and-weaknesses); [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class). Code: PLAN step 2 "Source elimination".

### cF02 Modified nodal analysis: TAKEN

- **What it is.** Nodal analysis plus one current and one row for each branch that has no "current as a function of voltage".
- **Reasoning.** It is F03 without the charge split. Its price is zero diagonals (row "KCL g" and every source row), which force pivoting; round 5 found that the matching this triggers made the mesh's cost depend on the order of node names, 0.7 s against 32 to 39 s.
- **Assumed; does it still hold?** Holds. The zero diagonals are why source elimination matters beyond its flops: it removes the need to match at all.
- **Improve or reopen.** None beyond S3.
- **Evidence.** measured counts. [F02 3. The full system](../sources/collection/formulations/02-modified-nodal-analysis.md#3-the-full-system-for-the-shared-circuit); [r5 check 1. Corrections](../sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan); [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy). Code: `src/device/technique/charge_flux_mna.zig`.

### cF04 Sparse tableau: DISCARDED

- **What it is.** Every branch current, branch voltage and node voltage is an unknown; KCL, KVL and each element's law are separate rows.
- **Reasoning.** On synthetic extractions under the best of three orderings it needs 7.4 times the unknowns, 3.6 times the fill, 4.7 to 6.0 times the factor work and is 800 times worse conditioned after scaling (solve error 8e-9 against 9e-15). The Newton iterates are identical, so it saves no iteration. The claim that "a good sparse solver collapses it to MNA" holds only for a pivot order that takes the trivial rows first, which is nodal analysis by construction.
- **Assumed; does it still hold?** **Re-judged under independence: still discarded.** Its extra rows are trivial pivots that parallelise, but they add nothing that was not already independent: devices are evaluated the same way and the coupled core is MNA's. And with evaluation ten times cheaper the factor is a larger share of the time than when it was judged, so 5 times the factor costs more now.
- **Improve or reopen.** Only a circuit full of elements with no voltage-controlled form, where MNA needs a branch row nearly everywhere.
- **Evidence.** measured counts, three matrices. [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy); [r3 formulations 2.2 What changes](../sources/r3/formulations/REPORT.md#22-what-changes-newton-f1b_monapy-part-3); [F04 5. How the tableau](../sources/collection/formulations/04-sparse-tableau.md#5-how-the-tableau-collapses-to-mna).

### cF05-loop Loop and cutset analysis: DISCARDED

- **What it is.** Unknowns are the currents of the links of a spanning tree, equations are voltage sums round each loop (or the dual with cutsets).
- **Reasoning.** On a 1,600-node rail mesh the fundamental loops give 3,145 unknowns, 3.4 times the factor work and a condition number 290 times worse (1.9e5 against 6.5e2), because every loop shares the long paths of the tree. Voltage-controlled devices must be inverted, which BSIM4 does not allow in closed form.
- **Assumed; does it still hold?** **Re-judged: still discarded.** It makes nothing independent, and its matrix is denser, so its solve sweep, the sequential part of a window, would be longer.
- **Improve or reopen.** None.
- **Evidence.** measured counts, one mesh. [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy); [F05 7. Complexity](../sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#7-complexity).

### cF05-hybrid Hybrid analysis that lowers the DAE index: DISCARDED

- **What it is.** Choose voltages for some branches and currents for others so that the equations left to integrate hold only the tree's capacitor voltages and the links' inductor currents. A capacitor across a source is then not a state at all; its current is computed afterwards. Under MNA that current is an unknown equal to the derivative of an input and the trapezoid makes it ring at twice its true size for ever.
- **Reasoning.** Rejected with the loop form as "3.4 times the work on a mesh; a causality switch equals a limiter", plus the cost of choosing the partition. The ringing it cures is cured more cheaply: by backward Euler after a breakpoint, by TR-BDF2, or by source elimination, which removes the branch.
- **Assumed; does it still hold?** The arithmetic verdict holds. **What was never considered is that this partition finds the true states**, the only values one time step passes to the next. In a window the sequential sweep needs to carry only those. In CMOS nearly every node has a capacitor, so the gain may be small there; on a post-layout net with resistive nodes it is not known.
- **Improve or reopen.** Count the states against the unknowns on the 13 cases, the busy set and one extraction (rank of `C`, minutes of work). Worth pursuing if states are under a third of the unknowns.
- **Evidence.** argued; index theory published (Takamatsu and Iwata, Estévez Schwarz and Tischendorf). [F05 What hybrid analysis](../sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#what-hybrid-analysis-does-differently); [F05 By-hand example](../sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#by-hand-example-a-cv-loop); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class).

**2026-12-22, campaign (machine).** Discard. The question it left, how many unknowns are true states, is counted now: in 24 cases of vs-ngspice, post-layout and the mesh among them, not one node is without a capacitor or a transistor's charge, against its own line of a third. A step must carry them all. [report](../../../research/campaign/machine/REPORT.md)

### r3-causality Junctions written current-controlled: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: the same as on a CPU: 10 against 18 iterations cold, 11 against 7 on a collapse; a count that no machine changes. It adds an unknown a junction and no round.

- **What it is.** Give a junction its current as an unknown and write `v = VT ln(1 + i/IS)`, so Newton works on the logarithm.
- **Reasoning.** From zero it takes 10 iterations against 18 for plain Newton, which is what junction limiting gives (11). When the junction collapses it is worse, 11 against 7. Verdict at the time: a limiter in another form.
- **Assumed; does it still hold?** Tested on one circuit with two junctions. It costs one unknown a junction, nothing per evaluation. Starts are now made by the wave order, so the cold start it helps is rarer.
- **Improve or reopen.** Bipolar and diode circuits where the wave order has one large component: compare with limiting on ten decks. Dead under 20% fewer iterations.
- **Evidence.** measured, one toy circuit. [r3 formulations 2.2 What changes](../sources/r3/formulations/REPORT.md#22-what-changes-newton-f1b_monapy-part-3); [F07 4. Walk-through](../sources/collection/formulations/07-acausal-equation-based-dae.md#4-walk-through-tearing-the-22-loop).

### cF06 MONA, magnetic-oriented nodal analysis: DISCARDED

- **What it is.** Unknowns are the time integrals of node voltages, plus the charges on capacitors and through sources; the index is one lower than MNA's.
- **Reasoning.** The index claims were checked numerically and hold (2 to 1 with a capacitor across a source, 1 to 0 without). The voltages it gives equal MNA's to 1.8e-15 V, so the answer and the Newton work are the same. It needs about 2.5 times the unknowns (28,100 against 11,201) and each capacitor as `v(q)`, the inverse of what a compact model supplies.
- **Assumed; does it still hold?** **Re-judged under independence: still discarded.** One backward-Euler step of MONA solves the same nonlinear system as one of MNA; steps are coupled as before. Inverting `q(v)` for BSIM4 would add a Newton solve a transistor inside each evaluation, which matters more now that an evaluation is 76 ns.
- **Lesson.** This is what the owner started the session from. It was measured, not only argued, and the reason is worth keeping: a lower index removes ringing in one current, not dependence between steps.
- **Improve or reopen.** Only if charges, not voltages, are what a method must carry between steps (an exact charge ledger in a window). Then MNA with `q` as an output already has them.
- **Evidence.** measured (toy), unknown count argued. [r3 formulations 2.3 MONA](../sources/r3/formulations/REPORT.md#23-mona-tested-numerically-f1b_monapy-parts-1-and-2); [F06 6. Strengths](../sources/collection/formulations/06-mona-magnetic-oriented-nodal.md#6-strengths-and-weaknesses).

### cF07 Acausal equations sorted before simulation: TAKEN

**2026-12-22, campaign.** Sorting unknowns into a block triangle is the block order of [r5w-order](04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken): on logic it leaves 3,000 blocks of one or two unknowns in 24 levels, and each block's few unknowns are solved directly. Exact block triangularity does not exist in a transistor circuit (gate capacitances couple back), so the order serves a relaxation, not an elimination. A card takes a level as one launch. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Match equations to unknowns, sort them into block lower triangular order, and solve each block alone; inside a block guess a few "tearing" variables and compute the rest. On the shared circuit the transistor pair becomes one scalar unknown and converges in 2 iterations, because the logarithm absorbs the exponential.
- **Reasoning.** Rejected for speed by argument: compile time grows quickly, there is no noise or periodic analysis, and torn equations can be fragile.
- **Assumed; does it still hold?** The rejection was of the whole toolchain. **Its core idea was taken twice under other names**: the wave order of the operating point ([r3-P4](03-operating-point-and-newton.md#r3-p4-wave-order-start-taken)) is this sorting, found again from the DC graph, and it cut a 10,000-transistor operating point from 412 iterations to 2. The same sorting of a time step, or of a window, has not been tried: with gate-to-drain capacitance every net feeds back a little, so the blocks are not exact, only a good order for a sweep.
- **Lesson.** A formulation discarded whole can hold the best idea of the study. Ask what its mechanism is before closing it.
- **Improve or reopen.** See [r5w-order](04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken): relax a window block by block in signal-flow order and count sweeps.
- **Evidence.** argued; mechanism measured in the core for DC. [F07 3. Structural](../sources/collection/formulations/07-acausal-equation-based-dae.md#3-structural-analysis-of-the-shared-circuit); [F07 4. Walk-through](../sources/collection/formulations/07-acausal-equation-based-dae.md#4-walk-through-tearing-the-22-loop); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class).

### cF07-index Index reduction by differentiating equations: DISCARDED

- **What it is.** Find an equation that no highest derivative can be matched to and differentiate it (Pantelides, dummy derivatives).
- **Reasoning.** The only index-2 variables circuits produce here are currents of sources across capacitors and voltages of inductor cutsets. An opening step that damps them costs less than a symbolic pass.
- **Assumed; does it still hold?** Holds. Shooting was the one place where it bit ([r5-BA1](05a-small-signal-periodic-envelope.md#r5-ba1-open-each-shooting-period-with-one-tr-bdf2-step-taken)), and one TR-BDF2 step fixed it.
- **Improve or reopen.** The build-time index check ([r4-Y4](02a-formulations.md#r4-y4-structural-index-check-at-build-time-open)) would tell when it is needed.
- **Evidence.** argued. [F07 5. Walk-through](../sources/collection/formulations/07-acausal-equation-based-dae.md#5-walk-through-index-reduction-on-the-cv-loop); [DECISIONS BA1](../../DECISIONS.md#round-5-step-0-a-clean-base).

**2026-12-22, campaign (machine).** Discard. One damped step after an event costs less. [report](../../../research/campaign/machine/REPORT.md)

### r4-Y4 Structural index check at build time: OPEN

- **What it is.** Decide from the netlist graph whether a circuit has a capacitor-source loop or an inductor-current-source cutset, and which variables will ring.
- **Reasoning.** Correct on the shared example, the loop and the cutset; 39 ms at 152,974 unknowns. Kept as a hook because the evidence is four small linear circuits, no controlled source, and the one real pattern had no index-2 variable.
- **Assumed; does it still hold?** Holds. It costs nothing to a run and would replace guesses about ringing by a warning.
- **Improve or reopen.** Run it on the 13 cases and on a deck with controlled sources. Build it if any user circuit is found to ring.
- **Evidence.** prototype, toy circuits. [r4 crossfield2 4. Structural analysis](../sources/r4/crossfield2/REPORT.md#4-structural-analysis-of-chargeflux-mna); [round-4 audit 4. Over-reach](../sources/lead/round4-AUDIT.md#4-over-reach); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).

**2026-12-22, campaign (machine).** Not now. A warning, 39 ms at 153k unknowns; no case rings. [report](../../../research/campaign/machine/REPORT.md)

### cF08 State space, the K-method and nodal DK: OPEN: re-judge

**2026-12-22, campaign, both paths.** The card's half stays open and is the card batch's question, the held device-free matrix. What this idea would add is a smaller one: only nodes that touch a transistor are kept, 71% of the unknowns on `digital_pll`, 63% on `caravel_clocking`, 58% on `housekeeping`, 81% on `RAM128`, 20% on `mgmt_protect` (counted, [ports](../../../research/campaign/paths/ports.txt)). Against a dense inverse of everything that is 24 times fewer bytes on `mgmt_protect`, 0.88 GB for 21, and 1.5 to 3 times on the others. Against a thinned inverse (mx-inverse, matrix batch: 51,988 entries on `digital_pll`) a dense one of either size is about a hundred times larger. So it deserves a run only if the card's plan ends up needing an exact dense inverse, and then on `mgmt_protect`.

- **What it is.** Do the linear algebra once: eliminate every linear node, keep the states, and solve each step a small system whose size is the number of nonlinear ports, `v = p + K f(v)`. `K` is the impedance the devices see, constant while the step size is. The states advance by a product with constant matrices.
- **Reasoning.** Rejected on two grounds: "the port Schur complement measured 1.15x" the work of the full factor, and most small-signal analyses are lost because `G` and `C` are gone. The 1.15 was measured on a synthetic deck of two supply meshes in which 6,401 of 11,201 unknowns touch a device, where eliminating the rest makes a dense border.
- **Assumed; does it still hold?** **The number does not transfer.** On `tran_post_200` about four fifths of the 1,094 unknowns are wire interiors between 200 transistors; condensing them, eight ladders to a vector, left 1.2 us of solve and test an iteration where the lane factor and solve take 6.0, in the round-5 prototype ([r5s-S7](02a-formulations.md#r5s-s7-ladder-condensation-open)). Two things changed since the discard: the solve is now a visible share, and **in a window the solve sweep is the sequential part**, so a shorter solve is a shorter floor. The small-signal objection vanishes when it is used as a reduction inside MNA and not as the formulation.
- **Lesson.** Judged on the matrix family that suits it least, then written down as a property of the formulation.
- **Improve or reopen.** On `tran_post_200` and one irregular extraction, count the flops of a sweep on ports and states against the full solve. Kill line: under 2x.
- **Evidence.** measured on two different structures, opposite results. [F08 1. The math](../sources/collection/formulations/08-state-space-k-method-dk.md#1-the-math); [r3 formulations 2.4 Tearing](../sources/r3/formulations/REPORT.md#24-tearing-as-a-formulation-f3_direct_depthpy-tear-40x40); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class); [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates). Code: [r5s-S7](02a-formulations.md#r5s-s7-ladder-condensation-open), not built.

### cF08-table Tabulating the nonlinear map: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: a spline that meets the tolerance gathers 512 bytes an output, 4.2 ns a transistor on an H100 and 7.4 on an A100 at the copy rate, ten times what computing it takes (0.44 and 0.75 ns, measured). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Store `f(v)` of a small port group on a grid and interpolate.
- **Reasoning.** For a transistor, a cubic spline over three voltages meets reltol 1e-3 only at 129 points an axis: 17 MB and 512 bytes gathered an output. The kernel is 368 instructions a transistor.
- **Assumed; does it still hold?** Stronger: the kernel got ten times cheaper and memory did not.
- **Improve or reopen.** None at three inputs. For one or two inputs see the device writer's verdicts.
- **Evidence.** prototype. [F08 7. Strengths](../sources/collection/formulations/08-state-space-k-method-dk.md#7-strengths-and-weaknesses); [r3 prelayout 1.1 Tables](../sources/r3/prelayout/REPORT.md#11-tables-and-splines-killed-measured-here--argued); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).

### cF09 Wave digital filters: DISCARDED

- **What it is.** Replace each port's voltage and current by an incident and a reflected wave; elements become local rules and connections become scattering junctions, so a tree of them needs no matrix.
- **Reasoning.** The matrix disappears only for series and parallel trees. Any other topology needs a junction with a dense scattering matrix; step size is fixed; only the trapezoid is available; AC and noise are lost.
- **Assumed; does it still hold?** **Re-judged under independence, because this formulation promises exactly that:** each device is solved alone and only the junctions couple. For a real netlist the junction is the whole linear network, so one scattering product costs what one solve does, and the device solves then iterate through it. The iteration converges in 63 sweeps with a poor port resistance and 5 with an adapted one, against 3 for Newton. More dependent sweeps, not fewer. Still discarded, on an argument.
- **Improve or reopen.** See [cF09-SIM](02a-formulations.md#cf09-sim-wave-domain-iteration-with-adapted-port-resistances-discarded), the part worth a count.
- **Evidence.** argued; toy counts. [F09 5. When the tree](../sources/collection/formulations/09-wave-digital-filters.md#5-when-the-tree-is-not-enough); [F09 6. SIM](../sources/collection/formulations/09-wave-digital-filters.md#6-sim-and-wave-domain-newtonraphson-by-hand); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class).

**2026-12-22, campaign (machine).** Discard. The junction of a real netlist is the whole linear network, and its sweeps are dependent rounds. [report](../../../research/campaign/machine/REPORT.md)

### cF09-SIM Wave-domain iteration with adapted port resistances: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: each device solved against the load line of the rest is r3-A7MOS, which fails to converge on 7 of 9 MOS circuits on any machine.

- **What it is.** Solve every device alone against a port resistance, scatter all waves through one constant matrix, repeat; setting each resistance to the device's own slope gives quadratic convergence.
- **Reasoning.** With constant resistances the matrix is factored once, so a sweep is a solve and no factor. Never proposed for the core, since only the collection describes it.
- **Assumed; does it still hold?** Two measured facts bear on it. The local solve "device against the load line of the rest" is A7, which failed on 7 of 9 MOS circuits. And the factor it saves is now 0.4 to 3.4 us an iteration. So it holds, by a neighbour's measurement.
- **Improve or reopen.** Junction-dominated circuits only, and only if A7 itself is revived.
- **Evidence.** argued from related measurements. [F09 6. SIM](../sources/collection/formulations/09-wave-digital-filters.md#6-sim-and-wave-domain-newtonraphson-by-hand); [r3 prelayout 3. Hard operating points](../sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here).

### cF10 Port-Hamiltonian form: DISCARDED

- **What it is.** Write the circuit by its stored energy and its power flows, and step with a discrete gradient so that energy balances exactly at every step.
- **Reasoning.** It buys structure, not cost: an implicit solve a step remains. BSIM4 supplies no energy function, and its charge partials are not symmetric, so none exists in general.
- **Assumed; does it still hold?** Holds. Nothing becomes independent. Its exact balance (mismatch 1e-21 J on the shared circuit) is attractive for lossless tanks, where the trapezoid is already neutral.
- **Improve or reopen.** None for speed. The energy balance could serve as an audit of oscillator runs.
- **Evidence.** argued; toy measured. [F10 4. Walk-through](../sources/collection/formulations/10-port-hamiltonian.md#4-walk-through-discrete-gradient-steps); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class).

**2026-12-22, campaign (machine).** Discard. BSIM4 has no energy function. [report](../../../research/campaign/machine/REPORT.md)

### cF11 Complementarity: DISCARDED

**2026-12-22, campaign (worse).** A buck converter at 2 MHz: backward Euler with the either-or condition errs 6.5 mV at 20 steps a cycle and 1.3 mV at 100, first order as expected; the event path reaches 0.7 mV with 2.0 steps a cycle and 0.5 mV with 2.9 where the diode stops. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Ideal diodes and switches as either-or conditions; one small combinatorial problem a step finds the on-off pattern, with no event search.
- **Reasoning.** Devices must be piecewise linear, so compact-model accuracy is lost; pivoting is sequential; accuracy is first order at a switch. B5's event location covers the core's events without it.
- **Assumed; does it still hold?** Holds for transistor circuits. For power converters with ideal switches, a workload no test case has, it takes fixed large steps where the core would restart at every edge.
- **Improve or reopen.** A buck converter at 2 MHz with ideal switches: steps against the event path at equal error. Relevant only if converters become a target.
- **Evidence.** argued; toy measured. [F11 3. Walk-through](../sources/collection/formulations/11-complementarity-lcp-nonsmooth.md#3-walk-through-an-ideal-diode-peak-detector); [F11 5. Strengths](../sources/collection/formulations/11-complementarity-lcp-nonsmooth.md#5-strengths-and-weaknesses); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class).

### cF12-LIM Latency insertion: DISCARDED

**2026-12-22, campaign.** **The old reason was wrong for circuits without wires.** The fastest node's `2 C / G`, taken at every accepted point, is as long as ngspice's own step on most of them: 231 explicit steps for 231 on a chain, 441 for 419 on `logic_100`, 464 for 416 on `logic_1k`, 267 for 213 on a ring, 618 for 258 on a sampler. My line (dead at ten times ngspice's iterations on every busy case) did not kill it. **With wires it is dead as argued:** 40,000 steps for 419 on `logic_100_rc`, 175,229 on a mesh of 100, so no extracted layout. These are least numbers: stability on the diagonal alone, first order, no accuracy asked. **What is at stake.** `logic_10k` is 101 steps of ngspice's: an evaluation of its 10,444 devices at each would be 1.1 million on a CPU, what the relaxation needs, without a Jacobian; on a card about 100 waits against the 198 of a window of steps. Accuracy will ask for more of them. The prototype with an error estimate is `cp-explicit`; this row follows its verdict. [report](../../../research/campaign/iterations/REPORT.md).

**2026-12-22, campaign, both paths.** The argument in this page was ten times off for circuits without wires, so it was measured. The fastest time constant of the real matrices is 2.5 to 7.5 ps on logic, SRAM, rings and chains and 0.7 on the sampler, not 1: explicit steps are possible there. Then the best explicit method, an adaptive one of third order that solves with C exactly and needs neither Newton nor a factor of G, was held against ngspice at equal error. It takes as many evaluations in a row as ngspice takes iterations, or more, on four of five circuits, and replacing the solve with C by four sweeps ruins it: 14 to 80 times the error. With wires the time constant is 16 to 26 fs, on a supply mesh 1.4: 39,000 to 370,000 steps. Latency insertion, of lower order and with parts added to the circuit, cannot do better. [counts](../../../research/campaign/paths/logs/explicit-1.txt).

- **What it is.** Give every node a capacitor and every branch an inductor, then update voltages and currents in turn, explicitly; no matrix, no Newton, and every node independent inside a step.
- **Reasoning.** The step is bounded by the smallest `sqrt(LC)`. On the synthetic mesh (70 S, 20 fF) that is about 17,000 explicit steps for one implicit 10 ps step. Inserted reactances change the circuit.
- **Assumed; does it still hold?** **Re-judged, because it is the one formulation with perfect independence inside a step.** It fails the owner's question, not only the flop count: it makes the chain of steps longer. Even without a mesh, a gate node of 1 fF at 1 mS has a 1 ps time constant, so a 2 ns run needs some 4,000 dependent explicit steps against 589 dependent iterations today.
- **Improve or reopen.** None for transistor circuits. For a very large passive RLC grid alone it remains the natural card method.
- **Evidence.** argued. [F12 A. Latency](../sources/collection/formulations/12-explicit-and-other-formulations.md#a-latency-insertion-method-lim); [r3 formulations 2.5 Verdict](../sources/r3/formulations/REPORT.md#25-verdict-per-formulation-and-hardware-class); [round 1 D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected).

### cF12-TLM Transmission-line stubs: DISCARDED

- **What it is.** Replace each capacitor and inductor by a line whose round trip is one step; the network between them is then resistive.
- **Reasoning.** Algebraically it is the trapezoid, step for step the wave digital result, and a resistive solve a step remains.
- **Assumed; does it still hold?** Holds: nothing gained, nothing made independent, except across a **real** delay. A physical transmission line longer than a step does decouple its two ends exactly for one delay.
- **Improve or reopen.** If board-level or long on-chip lines appear, cut the circuit there and step the halves in parallel. No source proposes it.
- **Evidence.** argued by equivalence, not run. [F12 B. Transmission-Line](../sources/collection/formulations/12-explicit-and-other-formulations.md#b-transmission-line-modelling-tlm-with-link-and-stub-elements).

**2026-12-22, campaign (machine).** Discard. It is the trapezoid; a resistive solve a step remains. [report](../../../research/campaign/machine/REPORT.md)

### cF12-sym Symbolic analysis and nullors: DISCARDED

- **What it is.** Keep element values as symbols and derive a formula for the response.
- **Reasoning.** Expressions grow factorially; linearised circuits only.
- **Assumed; does it still hold?** Holds. Useful as an oracle for small tests, which is how the closed forms in the collection are used.
- **Improve or reopen.** None.
- **Evidence.** argued. [F12 C. Symbolic](../sources/collection/formulations/12-explicit-and-other-formulations.md#c-symbolic-analysis-and-nullors).

**2026-12-22, campaign (machine).** Discard. Expressions grow factorially. [report](../../../research/campaign/machine/REPORT.md)

### cF12-comp Compiled simulation: TAKEN

- **What it is.** Turn models, and possibly the whole netlist, into specialised machine code.
- **Reasoning.** Taken for models, where it is the largest single gain of round 5 (900 to 78-87 ns). Discarded for the netlist ([r5s-D1](01-cost-model.md#r5s-d1-straight-line-code-generated-for-one-circuit-discarded)).
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** The kernel's kill lines are plan item 1A's.
- **Evidence.** prototype. [F12 D. Compiled](../sources/collection/formulations/12-explicit-and-other-formulations.md#d-compiled-simulation); [r5 evaluation 1. Where the nanoseconds](../sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go); [r5 small 5. Compiling](../sources/r5/small/REPORT.md#5-compiling-the-circuit-question-2). Code: PLAN 1A.

**2026-12-22, campaign (machine).** Take. 86 to 91 ns a transistor in the core at width 8 (AVX-512, runners). Built for BSIM4 on `main`. The kernel is 85 to 92% of the core's evaluate region. [report](../../../research/campaign/machine/REPORT.md)

### r3-tear Flat tearing: bordered block diagonal: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: the border of 678 to 2,743 nodes is factored each iteration in a chain of 1.1 to 4.4 ms on an H100 (1.6 us a step, measured), against 0.51 ms for the whole solve of a round. The blocks beside each other were the good half, and cg-couple keeps them without the border. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Cut the graph into blocks and a border; factor blocks alone, then a dense border.
- **Reasoning.** With 16, 64 and 256 blocks the border holds 678 to 2,743 nodes and the work is 17, 167 and 1,128 times nested dissection's, which is the same idea applied recursively.
- **Assumed; does it still hold?** The arithmetic is overwhelming at any cost an evaluation has. It was measured on two shared meshes; a circuit of loosely tied blocks (separate paths) has a small border, but nested dissection finds that too.
- **Improve or reopen.** None as a formulation.
- **Evidence.** measured counts. [r3 formulations 2.4 Tearing](../sources/r3/formulations/REPORT.md#24-tearing-as-a-formulation-f3_direct_depthpy-tear-40x40).

### r5s-S7 Ladder condensation: OPEN

- **What it is.** Eliminate the interior of every wire once a step, eight equal ladders to a vector, and iterate only on the transistors' nodes.
- **Reasoning.** An iteration needs 1.2 us of solve and convergence test where the lane factor and solve take 6.0, because the wires' part is factored once a step. It was left at "build if the tape still shows after replay", since it is worth about 2 ms of `tran_post_200`.
- **Assumed; does it still hold?** Its worth was priced as 2 ms of one core's run. **Inside a window it would shorten the sequential sweep, 2.7 us a step with the lane factor, to under 1.2**, which is a different argument for the same code. It needs repeated equal ladders for the lanes, which irregular wires will fill less well.
- **Improve or reopen.** Repeat on wires of random length. Kill line: under 2x against the lane factor.
- **Evidence.** prototype, regular ladders only. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates); [r5 small 6. Same-shape](../sources/r5/small/REPORT.md#6-same-shape-batching-question-3). Code: not in the plan.

### r5t-C9 Static condensation of the linear network: OPEN: re-judge

**2026-12-22, campaign, both paths.** The card's half stays open with cF08, which has the counts: 20 to 81% of a layout's unknowns touch a transistor.

- **What it is.** The same elimination seen as an ordering: linear-only unknowns first, so their part of the factor is redone only when the step size changes.
- **Reasoning.** Closed as a separate item because a linear-first ordering with partial refactoring already leaves 1.4% of columns a normal iterate on `tran_post_200`; what remains is the solve.
- **Assumed; does it still hold?** Partial refactoring was then found to compete with the lane factor and was not built ([r5t-R5](04a-steps-and-skipping.md#r5t-r5-partial-refactor-discarded)), so the reason given for closing this one no longer stands.
- **Lesson.** Closed because a second idea would cover it, and the second idea was closed later. Three discards in round 5 have that shape (this one, [r5t-C7](03-operating-point-and-newton.md#r5t-c7-skip-the-confirming-iterate-on-an-estimate-of-curvature-discarded), [r3-dedup](04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near)).
- **Improve or reopen.** As [r5s-S7](02a-formulations.md#r5s-s7-ladder-condensation-open), on irregular wires.
- **Evidence.** argued from counts. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 timeloop 2.4 R5 and R6](../sources/r5/timeloop/REPORT.md#24-r5-and-r6); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).
