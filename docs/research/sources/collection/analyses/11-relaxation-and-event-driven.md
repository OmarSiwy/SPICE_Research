# A11 · Relaxation methods and event-driven simulation

**What they are.** Ways of doing transient analysis without solving the whole circuit as one matrix at every step. *Relaxation* splits the circuit into blocks solved separately and iterated. *Event-driven* simulation skips work for parts of the circuit where nothing is changing.

> **Requirements.** R10: the circuit must be partitionable into blocks, and devices must expose enough state to decide that "nothing changed". Underneath, each block still needs R1, R2. Convergence of relaxation depends on how tightly the blocks are coupled.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md). Stimulus: the standard step. Backward Euler, $h$ = 2 µs.

## 1. Waveform relaxation (WR)

**Algorithm.**

1. Partition the circuit into subcircuits.
2. Guess the waveforms of all coupling variables over a whole time window.
3. For each subcircuit in turn: run a transient over the window, treating the other subcircuits' waveforms as known sources. (Using the newest available waveforms is the Gauss–Seidel variant.)
4. Repeat until the waveforms stop changing.

Each subcircuit can use its own time steps, and subcircuits can be simulated in parallel (Gauss–Jacobi variant).

**Where to cut decides everything.** Two partitions of the shared circuit over a 100 µs window (50 steps), compared against the direct solution:

**Partition A: cut at the inductor.** {d, e} | {out, $i_L$}. Block 1 gets $i_L(t)$ and returns $v_e(t)$. Block 2 gets $v_e(t)$ and integrates the filter.

**Partition B: cut at the base–emitter junction.** {d} | {e, out, $i_L$}. Block 1 gets $v_e(t)$ and returns $v_d(t)$. Block 2 gets $v_d(t)$ and returns the rest.

Largest error in $v_o(t)$ over the window after each sweep:

| Sweep | Partition A | Partition B |
|---|---|---|
| 1 | 1.7e-1 | 2.2e-1 |
| 2 | 1.0e-1 | 1.8e-1 |
| 4 | 5.1e-2 | 1.3e-1 |
| 6 | 1.1e-2 | 9.5e-2 |
| 8 | 1.3e-3 | 7.0e-2 |
| 10 | 9.0e-5 | 5.1e-2 |
| 12 | 1.1e-5 | — |
| 30 | — | 2.4e-3 |
| 60 | — | 2.6e-5 |

- **Partition A** speeds up as it goes (error ratios between successive sweeps: 0.60, 0.81, 0.61, 0.50, 0.43, 0.37, …). The coupling passes through an energy-storage element, which delays and weakens it; over a finite window the iteration is superlinear.
- **Partition B** converges at a fixed, slow rate of 0.857 per sweep. Predict it by hand from the DC loop gain of the cut:
 $$\frac{\partial v_d}{\partial v_e}\bigg|_{\text{block 1}}\cdot\frac{\partial v_e}{\partial v_d}\bigg|_{\text{block 2}} = \frac{g_\pi}{G_{11}}\cdot\frac{g_F + g_\pi}{G_{22} + 1/(R_s + R_L)} = 0.8936\cdot 0.9911 = 0.886$$
 The two nodes are coupled *algebraically and in both directions* through the junction. Nothing delays the coupling, so the window does not help.

**Rule:** cut across capacitors, inductors and one-way connections (a MOSFET gate). Never cut between two nodes joined by a strong, instantaneous, two-way element.

## 2. Related relaxation schemes

| Scheme | Relaxes | Notes |
|---|---|---|
| Timing simulation (MOTIS) | one Gauss–Seidel sweep per time step, no iteration | fast and approximate; MOS digital circuits |
| Iterated timing analysis (ITA) | Gauss–Seidel–Newton to convergence at each time step | accurate; same coupling limits as WR |
| Waveform relaxation | whole waveforms over a window | multirate; parallel |
| Multilevel Newton | inner Newton per subcircuit, outer Newton on the interface | robust for tight coupling; no convergence-rate problem |

## 3. Event-driven simulation: bypass and latency

**Idea.** Keep the single matrix, but skip work that would reproduce what is already known.

- **Device bypass:** if a device's terminal voltages have moved less than a tolerance since it was last evaluated, reuse its stored currents and conductances (extrapolated linearly).
- **Latency:** if a whole region has stopped changing, do not load it into the matrix or re-factor at all until an event wakes it.
- **Incremental matrix update:** when only a few devices changed, update the factorisation instead of rebuilding it.

Gnucap is built around these ideas: an event queue and incremental matrix update, aiming for the speed benefits of relaxation at full accuracy.

**Walk-through: bypass on the shared circuit.** 200 backward-Euler steps (400 µs), two nonlinear devices that need evaluation (M1 and Q1). The same 371 Newton iterations are performed in each case; what changes is how often a model is actually computed.

| Bypass tolerance | Device evaluations | Largest change in $v_o$ |
|---|---|---|
| none | 742 | — |
| relative $10^{-4}$ + 1 µV | 145 | 2.1e-8 V |
| relative $10^{-3}$ + 10 µV | 72 | 1.8e-6 V |

Eighty percent of the evaluations were unnecessary at a cost of 20 nV of accuracy. Within a time step, the second and later Newton iterations move the voltages by microvolts, and those are the evaluations that get skipped.

**Latency.** Continue for another 200 steps after the circuit has settled: with bypass, **zero** device evaluations occur in steps 201–400, against 400 without. A latent circuit costs nothing. Large digital-like circuits, where most gates are idle at any instant, are where this pays most.

## 4. How formulations differ

| Formulation | Relaxation / events |
|---|---|
| NA, MNA, f/q | natural: blocks are sub-matrices; bypass lives in the device layer |
| Sparse tableau | bypass per branch row |
| Acausal | BLT blocks *are* a partition found automatically; tearing is a form of relaxation with Newton on the tear variables |
| State-space | one precomputed model per block; coupling by iteration |
| WDF | SIM (F09 §6) is a relaxation in the wave domain; the free port resistances play the role of the partition's coupling strength |
| LIM | the extreme case: every node is its own block, updated explicitly |

## 5. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Blocks solve independently: natural parallelism and multirate stepping | Convergence rate set by coupling; tight two-way coupling can stall |
| Idle parts of a large circuit cost nothing | Feedback loops and floating capacitors between blocks are troublesome |
| No large matrix: memory scales with the biggest block | Automatic partitioning is hard for analog circuits |
| Event-driven bypass keeps full accuracy with a tolerance knob | Bookkeeping overhead; little gain when everything is active |

## 6. Complexity

$B$ blocks of size $N_b$, $W$ sweeps, $T_s$ steps.

**CPU.**

| Method | Time | Memory |
|---|---|---|
| Direct (reference) | $T_s \times I \times \text{LU}(N)$ | $O(z_{LU}(N))$ |
| Waveform relaxation | $W \times \sum_b T_{s,b} \times I \times \text{LU}(N_b)$; each block has its own step count | waveforms of all coupling variables: $O(T_s \times$ interface size$)$ |
| ITA | $T_s \times W_{step} \times \sum_b \text{LU}(N_b)$ | $O(\max_b z_{LU}(N_b))$ |
| Bypass | device evaluations drop to the *active* fraction; linear solve unchanged | cached device outputs: $O(m)$ |
| Latency + incremental update | work proportional to activity, not to circuit size | as direct |

Relaxation wins when $\sum_b \text{LU}(N_b) \ll \text{LU}(N)$ and $W$ is small; it loses when $W$ is large (partition B above would cost 60 sweeps).

**GPU.**

- *Gauss–Jacobi* relaxation is embarrassingly parallel across blocks and maps well to a GPU when blocks are similar in size and structure (arrays of identical cells). *Gauss–Seidel* is sequential across blocks and needs colouring to parallelise.
- Jacobi converges more slowly than Seidel, so the GPU buys throughput at the price of more sweeps.
- Bypass and latency work *against* GPU efficiency: they make the workload irregular and data-dependent, while a GPU is fastest evaluating everything uniformly. On a GPU it is usually better to evaluate all devices and skip nothing.

## 7. Where to see it

Gnucap (event queue, incremental matrix update, bypass options); ngspice has device bypass in many built-in models and an event-driven digital layer (XSPICE). Commercial fast-SPICE tools descend from relaxation and partitioning research.

Primary references: Lelarasmee, Ruehli & Sangiovanni-Vincentelli, "The waveform relaxation method for time-domain analysis of large scale integrated circuits," *IEEE Trans. CAD* 1(3):131–145, 1982; Newton & Sangiovanni-Vincentelli, "Relaxation-based electrical simulation," *IEEE Trans. CAD* 3(4):308–331, 1984; Rabbat, Sangiovanni-Vincentelli & Hsieh, "A multilevel Newton algorithm with macromodeling and latency for the analysis of large-scale nonlinear circuits in the time domain," *IEEE Trans. Circuits and Systems* 26(9):733–741, 1979; Davis, "An overview of algorithms in Gnucap," *Proc. 15th Biennial UGIM Symposium*, 2003.
