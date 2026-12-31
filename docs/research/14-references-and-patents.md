# 14. References, patents and licences

## The answer

- **Four things are not built because of a patent**, all on one page, [BLOCKED_OPTIMIZATIONS](../BLOCKED_OPTIMIZATIONS.md): no joint solve for the state and a crossing time; no summed matrix of skipped devices; no elimination inside the zeroed pattern of the new factor; no evaluation shared by transistors in one state while a run goes.
- **The owner decided to go on** with ideas near four older patents, of which three were shown as expired ([build brief, 2.5](sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research), [DECISIONS Brief 6.10](../DECISIONS.md#the-registered-items-and-the-time-loop)).
- **The owner decided, 29 December 2026,** that the start of ST15 goes in with US 8,060,355 and US 8,352,893 in view, after the elements were set side by side: it chooses an order alone, cuts nothing, recognises no circuit, and the whole is solved as one.
- **Nothing here is legal advice.** Status is what Google Patents displayed on one day; the page calls it an assumption. One title search an item was made, no clearance search.
- **The bundled BSIM4 source is non-commercial** (CC-BY-NC 4.0, [PROVENANCE, The production models](../PROVENANCE.md#the-production-models)).
- **Citations are mostly sound**: of 51 re-opened by two audits, 42 held, none was invented; the errors were in what a number was attached to.

## What to do

| Rule | Patent | What the code may do | Where it is held |
|---|---|---|---|
| **O-TI** | US 8,437,988 B2 (Texas Instruments): detect a crossing, then solve for state and time step together | locate the root on the accepted step's own curve, check by one evaluation, cut there or reject and clip | [DECISIONS O-TI](../DECISIONS.md#the-registered-items-and-the-time-loop); test in `src/base/events/locate.zig` |
| **O-BA** | US 10,002,217 | read each skipped device's own cells; never keep one summed conductance or capacitance matrix for them | [DECISIONS O-BA](../DECISIONS.md#the-linear-solver-plan-step-4); **binds first-order replay, PLAN 1C** |
| **O-NV** | US 9,170,836 | pass values through a per-worker buffer, store finished ones only | [DECISIONS O-NV](../DECISIONS.md#the-linear-solver-plan-step-4); replay, tiles and lane factor |

Before a new method near a listed patent: write the elements side by side as round 4 did ([r4 references, 3. Patents](sources/r4/references/REPORT.md#3-patents)), let the owner decide, record it in DECISIONS. Do not conclude anything.

When citing: open the source, mark it read, abstract, index or title; attach the number to the exact method, machine and baseline. A count is not a speed-up.

## What we measured

**Patents, as displayed on 2026-12-19** ([r4 references, 3. Patents](sources/r4/references/REPORT.md#3-patents); the two marked "round 5" are from PLAN).

| Patent | Subject | Near | Status shown | Read |
|---|---|---|---|---|
| US 8,437,988 B2 | threshold crossings with a joint solve | B5's events | **Active**, adjusted expiry 2031-12-10, three fees paid | independent claims, description |
| US 10,002,217 | summed stamps of bypassed devices (round 5) | first-order replay | not stated in this list's sources | see [PLAN, Binding rules](sources/lead/PLAN.md#binding-rules) |
| US 9,170,836 | refactor inside the L+U pattern (round 5) | every refactor | not stated in this list's sources | see [PLAN, Binding rules](sources/lead/PLAN.md#binding-rules) |
| **US 10,282,498** (Ansys) | nonlinear transient as one block matrix over all steps, groups of steps solved in parallel by slave nodes | **the window of steps, [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish)** | listed active to 2037-06-14 | by page summary only ([window 7](sources/r5/window/REPORT.md#7-prior-art-and-patents-question-6)) |
| US 10,984,163 | two overlapping periods | the window; we have neither element | not checked | by page summary only |
| US 7,555,416 B2 | linear networks and cells solved apart, matched at the interface | torn Krylov (N2) | Expired, fee related; lapse 2017-06-30 | claims 1, 10, 17; dependent claims not |
| US 6,518,742 B1 | warped multi-time oscillator analysis | S4 | Expired, fee related; 2019-10-29 | description in part, no claims |
| US 6,577,992 B1 | shared evaluation at equal voltages in a hierarchy | P2, and closer still the solved-stage memo | Expired, lifetime; 2019-05-07 | description in part, no claims |
| **US 8,832,635 B2** | memory cells' groups driven by a word line; model values stored by voltage state, others for idle groups | r3-dedup, not [rep-fold](verdicts/04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken) | listed active to 2032-12-10, seen 2026-12-28 | claims 1 to 9 |
| US 7,243,313 B1 | RC trees made smaller, equal nodes merged where the delay hardly changes | rep-fold, in its text and not in claim 1 | Expired, fee related; seen 2026-12-28 | claim 1, description in part |
| **US 8,302,076 B2** (Landmark Graphics); its continuation US 8,813,053 | the nodes of a distributed sparse system told apart as interior or boundary, the boundary ones given one of at most three codes by which codes may meet across an interface, for a parallel ILU | [own-tree](verdicts/06c-linear-solver-reuse-solve-sweeps.md#own-tree-a-solves-own-factor-made-and-swept-by-the-trees-parts-taken-planned): parts and the nodes above them from an elimination tree (HF6); no codes, no messages | Active, to 2031-08-31; the continuation Expired, fee related; shown on 2026-12-29 | all claims of both; the continuation's two independent ones, 1 and 11, are the first's without what a third code may connect |
| **US 7,783,465 B2** (Synopsys) | a circuit in loosely coupled partitions, its Jacobian split into M, fit for parallel work, and a coupling N; preconditioned to I + M^-1 N, that solved by a direct and an iterative method together, and every step from the partitioning on done again to make the systems smaller; in claim 1 the partitions are balanced in load. Dependent claims: the order from vertex separators (11, 33), a Krylov method (21) | own-tree and HF6: unknowns cut into parts balanced in work, with separators above them, by an elimination tree; one incomplete factor of the whole matrix, the few entries between branches left out of it; GCR on the whole matrix, no matrix split in M and N, none formed of the kind I + M^-1 N; nothing repeated on a smaller system | Active, to 2028-09-20, shown on 2026-12-29 | all claims |
| US 7,650,271 B2 | random device noise in a transient | A6 (which draws nothing) | Expired, fee related; lapse 2018-01-19 | independent claims |
| US 5,867,416; 6,182,270 | harmonic balance with a compressed matrix, and a preconditioner of compressed blocks | hb-fast, hb-march; we compress nothing | both Expired, lifetime; 2017-04-02 and 2017-11-20, shown on 2026-12-28 | first claims by summary only |
| **US 9,002,692 B2** (Synopsys) | a Newton iteration run only where a value from second order effects passes a threshold and convergence is not reached | [ce-certify](verdicts/04a-steps-and-skipping.md#ce-certify-no-linear-system-when-every-device-replays-open-the-owner-decides) beside ground-row, r5t-C7, ce-early | listed active to 2033-11-18, seen 2026-12-28 | claims 1 to 11 |
| **US 9,507,894 B1** (Cadence) | a steady state found on a transient's output, one period more, the harmonic at which its power in time and by frequency meet, as the count for a balance | [four-stop](verdicts/05a-small-signal-periodic-envelope.md#four-stop-a-transient-that-repeats-itself-is-not-run-to-its-end-open-the-owner-decides); [hb-grow](verdicts/05a-small-signal-periodic-envelope.md#hb-grow-samples-that-grow-with-newtons-rounds-the-last-residual-the-check-open-the-owner-decides-patents-lie-near), side by side there; `.four`'s early end | Active, to 2034-07-08, shown on 2026-12-28 | all 27 claims |
| US 5,610,847 A (Cadence) | Fourier coefficients of a simulated wave from polynomials between its points, each times the integral of its power of time | [four-bend](verdicts/05a-small-signal-periodic-envelope.md#four-bend-the-harmonics-as-integrals-over-the-steps-each-with-its-bend-discarded) | Expired, lifetime (2014-10-28), seen 2026-12-28 | claims 1 to 6 |
| US 5,537,329; US 5,689,685; US 6,023,573 (AT&T, later Lucent and Agere) | a circuit's frequency response from a block tridiagonal matrix that Lanczos' process makes of it, its poles and zeros from that matrix's eigenvalues and used for the response | [pz-windows](verdicts/05a-small-signal-periodic-envelope.md#pz-windows-every-root-of-a-large-pencil-by-windows-of-shift-and-invert-taken): Arnoldi about many shifts for every eigenvalue of the whole pencil, no reduced model and no response made of it | all three Expired, lifetime, seen 2026-12-29 | claims 1 to 6 of the first, the others by title. Two searches for a patent on poles by many shifts or on counting them by a determinant found none; no clearance search |
| **US 10,423,744** (Cadence) | harmonic balance of several tones on a lattice of fewer points, by a sparse cut of the frequencies and transforms of fewer dimensions | hb-grow: one tone, equal samples, no cut and no lattice. Several tones would come near | Active, to 2037-06-10, shown on 2026-12-28 | claims 1 to 8, part of 9 |
| US 8,473,533 B1 | a direct factor of the balance's block matrix, its zeros found on a scalar test matrix | nothing here: we form no such matrix | Active, to 2031-08-16, shown on 2026-12-28 | claims 1 to 3, part of 4 |
| US 6,154,716 | preconditioner blocks shared by harmonics that are nearly equal | hb-order groups eight harmonics and shares no block | Expired, lifetime, shown on 2026-12-28 | by summary only |
| **US 8,131,521 B1** (AWR-APLAC, now Cadence) | blocks of a circuit with sets of frequencies of their own in one steady state | hb-grow, side by side there; hb-nodes nearer, closed | Active, to 2029-12-24, shown on 2026-12-28 | all 33 claims |
| **US 8,209,154 B2** (Synopsys) | phase noise: systems preconditioned in time and by frequency, and a choice between their solutions | hb-march and `.pnoise`'s march, built before it was seen (P6, P18) | Active, to 2030-03-11, shown on 2026-12-28 | all 21 claims |
| US 5,666,367; 5,808,915 | a subset of the frequencies at each node an iteration, by the residual; a part of the Jacobian's spectra stored | hb-grow, hb-nodes | both Expired, lifetime, shown on 2026-12-28 | all claims |
| US 7,765,497; 8,200,470; 7,627,844; 8,260,600 | multigrid and large RC networks, adaptive iteration | N2 | title only | no |
| **US 8,060,355 B2** (Synopsys) | a netlist cut into blocks at power nets and rails, a sparse solver's topology to find potential partitions, a cost function (memory, type of simulator) for the final cuts, the blocks simulated by themselves with inputs from one another; in its text a gate's voltage hangs weakly on the gate's own current | gate-leak: an order for a start; no block is simulated by itself, the whole circuit is solved as one matrix, no cost function | Active, shown on 2026-12-29 | independent claims 1 and 7 |
| US 8,352,893 B1 (Mentor Graphics) | current mirrors and differential pairs recognised, strongly connected subcircuits in a loop with them grouped into one | gate-leak, r3-P4: components of the matrix, nothing recognised | Active, shown on 2026-12-29 | independent claims 1, 13, 20 |
| US 7,373,289; 9,348,957; 6,480,816; 8,453,102 | isomorphism, repetitive simulation, dynamic partitions, hierarchical variation | P2, P4, B4 | title only | no |
| US 6,151,698, US 6,636,839, US 6,493,849 (Cadence; Telichevesky, Kundert, White) | the periodic steady state by products with the period's map and an iterative solver; what one small-signal frequency found used at the others | matrix-free shooting (P17), one space of answers for all frequencies (P19) | all three "Expired - Lifetime"; adjusted expiration 8 and 19 December 2017 for the later two, the first filed 28 April 1997 | Google Patents, 28 December 2026. A search for one of Gourary, Rusakov, Ulyanov, Zharov and Mulvaney (their paper of DATE 2003 is what P19 cites) found US 7,007,253 alone, on distortion |

**Papers whose status changed or whose number is easy to misuse.**

| Source | Say | Do not say | Status |
|---|---|---|---|
| Li and Shi, DATE 2005 | 3.05 to 7.61x, one 18.02x, against SPICE3 without factor replay | "expect 3 to 18x" | read (r3) |
| Yamazaki et al., ICPP 2020 | 12.4x over cuSPARSE on a V100 for the *partitioned inverse* | as evidence for inverted pivot blocks | read |
| Pothen and Alvarado, SISSC 13(2), 1992 | 16x fewer steps on eleven structural matrices | on circuits | read (r3) |
| Jonsson and Lelong, arXiv 2109.08393 | 1.2e3 to 6.8e7x below 1e-4 against a *theoretical* count; 3.2x near 1e-3; fails near 1e5 variables | as measured speed-up | read |
| Singhee and Rutenbar, ISQED 2007 | 1.9 to 51x with sensitivity-ordered points; scrambling hurt | for our unordered scrambled plan | read |
| Kim, Jones, Horowitz, TCAS-I 57(7), 2010 | about 100 to 1,000x against 1,000 samples, small variations | "error past 10% at 39% mismatch" (never checkable) | abstract |
| GATSPI, arXiv 2203.06117 | kernel 28 to 1,198x against one core | "92 to 1,198x", "smallest design, smallest gain" | read |
| Börner and Güttel, arXiv 2506.11657 | 19 shifted solves against 217 at 81,174 unknowns | "over 10x faster" (two statements joined) | read |
| Liang et al., arXiv 2505.02977v2 | AmgX 10 iterations, 68 ms against 40, 527 ms, one row of fifteen | as a general verdict | read |
| Doménech-Asensi and Kazmierski, CSSP 43(10), 2024 | explicit integration on a GPU | "parallel in time" | abstract |
| NVIDIA cuBLAS post, October 2025 | up to 2.3x on GB200, 13x on a Blackwell workstation card | 23x, or anything about Hopper | read |
| Carson and Higham, SISC 40(2), 2018 | f32 factor: refinement to a condition of 1e8, GMRES to 1e16, sufficient conditions | "free to 1e7" as a rule | read (r3) |
| Chen, CKTSO, arXiv 2411.14082 | factor 4.86x, solve 2.3x at 16 threads | | read |
| Demir, Liu, Sangiovanni-Vincentelli, ICCAD 1994 | the forward noise method carries m(m+1)/2 unknowns | | read (r3) |
| Narayan and Roychowdhury, TCAS-I 50(7), 2003 | the warped envelope's equation | its sampling law (not legible on the copy) | read |
| Tinttunen, Dautbegovic and Karanko (two of them inventors of US 8,131,521), ICESTARS deliverable D2.12, 12 October 2010 | the number of harmonics changed during an analysis and raised until the spectrum stands; a preconditioner changed when the iterations grow | a speedup by the first: it gives none | read |
| Dong and Li, TCAD 2007, [doi](https://doi.org/10.1109/TCAD.2007.907018); TCAD 2009, [doi](https://doi.org/10.1109/TCAD.2009.2014000) | preconditioners by levels of the circuit, over several machines | on a balance that takes 1 to 3 Krylov steps a round, as here | records only |
| Paige and Tarjan, SIAM J. Comput. 16(6), 1987, 973-989, [doi](https://doi.org/10.1137/0216062) | partition refinement with a work list, all but the largest part put back | | abstract |
| Berkholz, Bonsma and Grohe, Theory Comput. Syst. 60(4), 2017, 581-614, [doi](https://doi.org/10.1007/s00224-016-9686-0) | colour refinement in O((n + m) log n), and none of its kind faster | | abstract |
| Tognazzi, Tribastone, Tschaikowski and Vandin, IEEE TAC 67(7), 2022, 3484-3493, [doi](https://doi.org/10.1109/TAC.2021.3108530); CDC 2018, 3771-3776, [doi](https://doi.org/10.1109/CDC.2018.8619710) | variables of a linear system with constraints that are equal at all times, found by refinement, on electrical networks | as a result on transistors | abstracts |
| Stewart, Golubitsky and Pivato, SIAM J. Appl. Dyn. Syst. 2(4), 2003, 609-646, [doi](https://doi.org/10.1137/S1111111103419896) | cells with like inputs may move as one, without a symmetry of the whole | | abstract |
| Grohe, Kersting, Mladenov and Selman, ESA 2014, 505-516, [doi](https://doi.org/10.1007/978-3-662-44777-2_42) | a linear program solved on its colour classes | | abstract |
| Cardelli, Tribastone, Tschaikowski and Vandin, QEST 2018, LNCS 11024, 104-121, [doi](https://doi.org/10.1007/978-3-319-99154-2_7), arXiv 1807.06888 | nearly equal variables of polynomial equations lumped with a guaranteed bound; a linear RC tree of depth 7 with 0.01% of tolerance in 474 s, depth 8 over three hours, perturbations "up to ca 0.1% at best" | as a bound for transistors or percents | read |
| Sorrentino and Pecora, Chaos 26(9), 2016, [doi](https://doi.org/10.1063/1.4961967) | clusters of nearly equal oscillators, their stability | as an error bound | abstract |
| Kundert, CICC 1994, 25-28, [doi](https://doi.org/10.1109/CICC.1994.379774) | Fourier analysis for circuit simulators; what the method is, by his patent US 5,610,847 | any number of the paper | title |
| Ericsson and Ruhe, Math. Comp. 35 (1980) 1251-1268, [doi](https://doi.org/10.1090/S0025-5718-1980-0583502-2) | one shift after the other, and a count that proves the slice whole, for symmetric pencils | any time of ours | abstract |
| Grimes, Lewis and Simon, SIMAX 15 (1994) 228-272, [doi](https://doi.org/10.1137/S0895479888151111) | where the next shift goes | the same | title |
| Kamgnia and Philippe, ETNA 40 (2013) 1-16, [arXiv](https://arxiv.org/abs/1110.4797) | eigenvalues inside a curve counted by the argument of a sparse factor's determinant; ours takes its size on circles in place of its argument | the same | abstract |
| Beyn, LAA 436 (2012) 3839-3863, [doi](https://doi.org/10.1016/j.laa.2011.03.030); Sakurai and Sugiura, JCAM 159 (2003) 119-128, [doi](https://doi.org/10.1016/S0377-0427(03)00565-X) | eigenvalues inside a contour from integrals of the resolvent | a time of ours: closed by its count | title |
| Bini, Gemignani and Tisseur, SIMAX 27 (2005) 153-175, [doi](https://doi.org/10.1137/S0895479803429788); Bini and Noferini, LAA 439 (2013) 1130-1149, [doi](https://doi.org/10.1016/j.laa.2013.02.024) | Ehrlich-Aberth for eigenvalues | the same | abstract of the first |
| Monshizadeh and van der Schaft, arXiv 1403.4789; Jongsma, Mlinaric, Grundel, Benner and Trentelman, arXiv 1610.02432 | linear networks clustered, the error exact or bounded where the partition is almost equitable | on nonlinear circuits | abstracts |

**The teaching collection's 46 recalled references** ([r4 references, 1. The dagger entries](sources/r4/references/REPORT.md#1-the-dagger-entries-of-referencesmd)): 39 confirmed against an index, 1 corrected (Pelgrom 1989 is JSSC 24(5):1433-1439), 4 in a secondary bibliography only (Chua and Lin; Najm; Kundert 1995; Middlebrook 1975), 1 by title (Hui and Christopoulos), 1 unreachable (Kundert's 1986 chapter). Read in full: none. Settled conflicts: Ho, Ruehli, Brennan is pp. 504-509; Yeh, Abel, Smith is issue 4. [Copy of the list](sources/collection/REFERENCES.md); three wrong DOIs to avoid are at the end of [r4 references, Sources](sources/r4/references/REPORT.md#sources).

## Closed, and why

- Joint solve at a crossing, summed stamps, in-place elimination: owner rules, not to be reopened by a builder.
- Legal review of US 8,437,988 against B5: overtaken by O-TI, which removes the element.
- "Expect 23x from emulated FP64": the post says 13x ([r3 audit, 3. Citations](sources/r3/audit/AUDIT.md#3-citations)).

## Open

0. **US 10,282,498 against the window of steps**: the owner decided on 2026-12-22 to build regardless (relayed by the lead). Its claims were read only through a page summary, and nobody has compared them element by element. The design being built follows the study's rule: one step a lane, dealt round-robin, never consecutive steps to one worker as a group.
1. **O-BA is recorded under the linear solver and binds replay.** Whoever builds PLAN 1C must read it; without replay two cases fall to 2.6 and 2.9x at the low estimate ([r5 check, 8. Combined estimate](sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads)).
2. **No search is recorded** for the items that now carry the plan: straight-line kernels, awake threads, the lane factor, the stage memo (REF-P6). The memo is nearer to US 6,577,992 than anything built before (REF-P4).
3. **Licence**: say in the README and in `-Dmodels` that the default BSIM4 is non-commercial (T-Lic).
4. Never opened: the dependent claims of US 7,555,416; all claims of 6,577,992 and 6,518,742; Hocevar, Lightner and Trick 1983 (IEEE TCAD 2:180-192), the origin of control variates in circuits.
5. Quoted from memory: Giles 2008, equation 12, unverified; the code that used it (`src/estimate`) is gone since 26 December 2026.

## Where it lives in the code

`docs/DECISIONS.md` (O-TI, O-BA, O-NV, brief 6.10), `docs/PROVENANCE.md` (every borrowed file with branch, commit and how), `models/LICENSES.md`, the "Cites" line of each file's header. State: built. Missing: a check that a cited decision exists.

## References

Lists that hold the rest, all copied here: [round 4's corrected bibliography](sources/r4/references/REPORT.md#4-corrected-bibliography-for-the-whole-set), [round 2, H. Sources](sources/lead/RESEARCH-challengers-v2.md#h-sources), [round 1, F. Sources](sources/lead/RESEARCH-challengers.md#f-sources), [r3 audit, 3. Citations](sources/r3/audit/AUDIT.md#3-citations) (26 re-opened), [r4 audit, 3. Citations](sources/r4/audit/AUDIT.md#3-citations) (25 re-opened). Topic files 01 to 11 give the papers behind each method.
Verdicts: [patents, rules and licences](verdicts/14-references-and-patents.md).
