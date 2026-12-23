# Lessons from the linear solver's sources

Each: the rule, what happened, how to avoid it. Reasoning per idea is in [verdicts/](verdicts/).

1. **Shuffle before you believe.** Four rounds and a prototype were tested on natural node numbers. Renumbered, the prototype gave finite, wrong voltages on 5 of 9 orders, and the mesh ran 50 times slower in our core and 19 to 57 times slower in KLU ([[chk|1. Corrections]]). Every solver test runs 100 random numberings and checks residuals.
2. **Get real structure first.** Two rounds of synthetic decks promised 15 to 48x from tearing the supply mesh. The first real netlist said 2x: the wires make the matrix thick ([[net|1. Verdicts first]]). Spend the first day on real inputs.
3. **Vary the values too.** N3's 62x rested on small blocks that existed because device entries cancelled exactly in the value model. A spread on gm merged them ([[big|4.2 N3 on every design]]). Fill depends on structure, iterations on values: draw several.
4. **Count calls before tuning kernels.** Three builders improved a 1.4 ms replay while ten 45 ms fallbacks took 80% of the run ([[aud|3. The fails]]). Print fallbacks, fresh factors and iterations beside every time.
5. **Fix the start before the solver.** Tiles, fronts, pipelining, METIS and N2 were all tuned on one mesh that needed 41 iterations only because its start was poor. Two iterations made most of it unnecessary ([[chk|5. Solver S4 and S5]]).
6. **Port the whole method.** Stage 1 of the supernode lever landed without stage 2, the partitioned inverse without its reordering, nested dissection without node refinement. Each half looked like a refutation ([[fid|1. The fidelity table]]). Name the missing half in the verdict and use the published result as oracle.
7. **Compare against the newest branch and the best baseline.** The multifrontal kernel beat an 11.5 ms factor that another branch had already cut to 1.4 ms. Round 1's gain was halved by using a better ordering for the baseline ([[r2|A1. Rail-torn]]).
8. **Pair and rotate timings.** Unpaired, prefetch looked 1.35x faster; paired, 0.99x ([[sol|4. Prefetch]]). On this shared host nothing under 5% counts.
9. **One physical core judges no threading.** The spinning pool was reverted on two hyperthreads of one core and is now a plan item. A simulation without memory cost promised 10.7x where real cores gave 2.5 to 4.1x ([[mod|Kill lines]]).
10. **A verdict belongs to its costs.** Values-only confirmation was judged by evaluation time, partial refactor by devices that replay now leaves untouched, AC reduction by circuits of 100 stages. When evaluation goes from 1 us to 76 ns, read the discards again.
11. **A verdict also belongs to its unit.** Most discards count work *per matrix*. Sharing one factor among many matrices looks bad there and good in a batch: Y5c, B2, constant columns first, a stale factor.
12. **When a reopen condition is met, act on it.** Stale-factor Krylov was to reopen at 10 solves a factor. Round 4 measured 93 to 555, wrote it down, and moved on ([[big|2. Larger designs]]).
13. **An idea in a survey table needs a verdict.** Ten orderings, bordered blocks, variable chord, recycling and RC reduction were each named once, in a table or a file list, and never judged.
14. **Write down the number that closed it.** Relaxed supernodes were "measured, not yet used" with no figure. Large-design symbolic times of 17 to 26 s sat in an unreported log. Decisions OR3 and OR4 are cited by the code and exist nowhere.
15. **Give a verdict a date.** Thirteen of ESpice's sixteen switches waited for a deciding run nobody scheduled ([[es18|Verdicts]]).
16. **One region's name is not its cause.** Ordering was rewritten to fix a "symbolic" region of which it was 0.4% ([[chk|1. Corrections]]). Attribute first.
17. **Layout and loop order are one decision.** Lanes sat side by side in memory while the loop took eight at a time, reading the factor eight times over: 2 to 6x lost ([[aud|3. The fails]]).
18. **Fix siblings together.** AC got cache-sized segments; noise and S-parameters kept the old loop. The sparse product has the replay's fault and is in no plan item.
19. **The register block is a property of the machine.** The tile that wins 14x with 32 registers loses to the plain walk with 16 (`examples/supernode_tile.c`).
20. **Check patents before the prototype.** The fastest lane factor was written in the exact form of an active claim; a small buffer avoided it at 0 to 2% ([[sol|7. Patents]]).
21. **Do not quote a constant as a measurement.** "Flat past eight threads" was a cap in the code that three rounds repeated ([[a3|(c) ]]).
