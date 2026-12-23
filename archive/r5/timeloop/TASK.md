# Topic `timeloop`: fewer Newton iterations, fewer steps, more steps at once

Everything above the linear solver and the device. Today the core takes exactly ngspice's time points, rejections and iterations.

Questions:
1. Parallelism across the time axis at SPICE accuracy: WavePipe (backward and forward pipelining; check whether its patents are in force), speculative next steps computed by idle cores while the current one iterates (accept bitwise-identical results or discard), parallel LTE trials at several step sizes, parallel-in-time (Parareal, PFASST, ParaExp) on stiff circuits. Count from real step logs of our transient cases how often a speculative next step would be accepted.
2. Fewer Newton iterations per step at the same tolerance: better predictors (what ngspice's predictor is, higher order, per-device), the distribution of iterations per step on our cases, Newton with a frozen Jacobian and certified contraction, inexact Newton's forcing terms, Anderson and nonlinear preconditioning (ASPIN, RASPEN).
3. Linear parts: post-layout nets are mostly linear RC. Exact static condensation (Schur complement of the linear subnetwork, refactored only when h changes), TICER-style node elimination with a certified error, PRIMA-type reduction with passivity, exponential integrators for the linear part. The gain on `tran_post_200` and `tran_post_2k`, and on real nets with thousands of RC per device.
4. Latency and multirate at tolerance: how much of the 10k chain is quiet at each time point? Event-driven partitions, waveform relaxation, isolation by classes, against the P1 and P2 bypass results already measured (they lost: say why this would not).
5. DC sweeps: segments, predictor order, chord iterations, and evaluation in lanes across sweep points against warm starting along them. What is the smallest number of evaluations a point?
6. Operating point: does anything beat P4 at 10k and the ladder on the mesh?
