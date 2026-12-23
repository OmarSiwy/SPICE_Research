# Lessons from the sources of `solve`

Each as: the rule, what happened, how to avoid it.

1. **Say which question a discard answers.** Waveform relaxation, multirate and pipelining were closed because "replay takes the evaluations" ({tl:1. Candidates}). That answers "does it save work", not "does it free the chain". Record both answers.
2. **Do not close an idea because another one will cover it.** <<r5t-C7>> and <<r5t-C9>> were closed since pipelining and partial refactoring would take their gain; both of those were then closed ({ck:7. Interactions}). Write the dependency into the ledger, so that closing one reopens the other.
3. **Compare methods at equal error, never at equal tolerance.** TR-BDF2 looked 3.5 times better at twice the error; at matched accuracy half was left ({c2:A9}). One-solve methods were declared dead at 2.2 times the error and were never matched (<<r1-A14>>).
4. **Price with the costs the idea will meet.** The lockstep team was timed with a 740 ns device while the kernel takes 76 ({mod:Kill lines}). ParaDiag was judged by one laptop card's lane (<<r1-A8>>). Re-price every open idea when a cost falls tenfold.
5. **Quiet circuits hide errors.** The 13 cases could not show that the step bound was wrong on 1,254 of 1,260 attempts; twelve busy cases did ({vs:8.}). Every claim needs a quiet and a busy case.
6. **Shuffle the input.** A solver prototype gave wrong voltages on 5 of 9 node numberings, and mesh cost depended on names by 50 times ({ck:1. Corrections}).
7. **Know the baseline.** Round 3 compared Newton modes with "no predictor"; ngspice has one, so gains were overstated by 13 to 26% ({tl:3. The deaths}). The PLL's "12.6 to 16 times" used the dearer of two baselines ({a4:4. Over-reach}).
8. **A number belongs to the matrix family it came from.** Port elimination cost 1.15x on meshes and leaves a fifth of the solver's time on ladders (<<cF08>>). Torn Krylov gained 15 to 48x on a synthetic family and failed on six of six real designs ({br:2.5}).
9. **A formulation discarded whole may hold the best idea.** Sorting equations was rejected with the Modelica toolchain; the same sorting is the wave-order start, which cut 412 iterations to 2 (<<cF07>>, <<r3-P4>>).
10. **A retired lever may need one change, not burial.** Bit-exact bypass skipped 0.06 to 4.7%; the same test at `vntol` removes up to 99.5% (<<r5t-R1>>).
11. **Ask for a better start before a faster solver.** The torn start made a new front kernel, its threading and most of a second pattern unnecessary ({ck:5. Solver}).
12. **Keep the acceptance test when removing unknowns.** Eliminating sources changed 589 iterations to 571 until the source's current was tested again ({sm:S2 and S3}).
13. **Rebuild independently.** Replay's written algorithm lacked a rule its code had; the second implementation found it ({sm:2. Independent}).
14. **Built is not reachable.** Sampled noise, multilevel sampling and harmonic balance passed their oracles and ran for nobody: no trajectory was recorded, no hint filled ({fid:1. The fidelity table}). An item is done when a session runs it unpinned.
15. **Half a method ported looks finished.** One stage of a two-stage factor kernel and a weaker partitioner were marked built ({fid:1. The fidelity table}). Compare with the source's own numbers.
16. **Iteration counts from a poor start are noise.** A change of 1e-12 in resistors moved one from 41 to 53 ({ck:3. Runtime}).
17. **State the oracle.** "Fails" has meant both "differs from ngspice" and "is wrong". ngspice's default run is itself 10 to 67 mV off on busy cases ({vs:7.}).
18. **"Sequential" is a property of a formulation of the loop.** Every round accepted that steps cannot be parallel. What is sequential after linearising is one sweep of solves (<<r5w-W>>).
19. **Trust the audited figure.** "6 times fewer evaluations on a chain" was 2.1 on a rerun ({a3:1.2 Mismatches}); and the phased thread loop's speedups were quoted although the emulator behind them had failed its own check ({mod:Kill lines}).
20. **Toys are honest only with their omissions listed.** The window's toy leaves out limiting, adaptive grids, replay and one evaluation a round at retirement.
