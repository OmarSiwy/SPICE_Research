# Topic `runtime`: getting many cores to a fine-grained solver

Measured: a fork and join costs 11 to 29 us at 2 to 16 workers (futex wake and sleep), the work per batch is 2 to 161 transistors at about 1 us each, so evaluation scales 1.0x on 100 transistors, 2.4x on 1k, 8x on 10k, though the kernel itself scales 24 to 30x. This is the largest single loss.

Questions:
1. Which execution model fits a Newton loop whose whole iteration is 30 to 200 us? Compare at least: spin-then-park fork and join; one persistent parallel region per analysis (SPMD: every worker runs the whole time loop, meeting at barriers); dataflow over a static schedule compiled at the symbolic step (evaluate, assemble, factor subtree, solve, converge as one task graph, no global barrier); work stealing. Look at HPC and games: hierarchical and dissemination barriers, sense-reversing barriers, `umwait`/`tpause`/`monitorx`, OpenMP runtimes' blocktime, Cilk, oneTBB, Taskflow, CKTSO's and NICSLU's pipelines, Kokkos teams, audio engines' real-time graphs.
2. Placement: owner computes, first touch, CCX-aware grouping on Zen 4 (8 cores an L3), false sharing, deterministic reduction in chunk order (1 worker must equal N workers bitwise).
3. The critical path of each of the 13 cases: build the dependency graph of one Newton iteration from the real circuits and compute the best possible speedup at 16 cores with zero overhead, then with 0.5, 1, 2 and 5 us per synchronisation. This table decides what is reachable at all.
4. The cost of spinning on shared or oversubscribed hosts, and how to detect and back off.
5. Memory: which allocation strategy each phase should use (arena per topology, arena per analysis, per-worker bump, huge pages, first touch by owner, cache-line and vector alignment), measured where it matters (page faults and TLB misses of the 10k cases).
