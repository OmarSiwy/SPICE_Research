# Topic `small`: the cases that miss 3x, and ideas from outside the field

By every estimate `op_chain_100` (2.2 ms), `tran_chain_100` (84 ms), `tran_post_200` (180 ms) and the sweeps stay under or near 3x against stock ngspice even after all planned work. Threads barely help 100 transistors. These sizes are most of what an analog designer runs.

Questions:
1. Time budget: account for every microsecond of these cases today (build a probe run of `/home/claude/work/circuit-core/research/vs-ngspice` or use its logs), state what the theoretical floor is on one core with AVX-512 and on 16, and say plainly whether 3x is possible and what must be true for it.
2. Compiling the circuit: generated straight-line code for one topology (assembly, factor, solve, convergence) by copy-and-patch JIT, templates or a flat tape; what KLU-generated code and SymPy/CVXGEN/CasADi style solvers achieve on under 2,000 unknowns; the compile time that must be repaid.
3. Same-shape batching: a chain of identical stages evaluated and factored as SIMD lanes over isomorphic subcircuits (hierarchy-aware lanes: every inverter's block in one lane); how much of a real netlist is isomorphic (round 3 netlists has decks).
4. Ideas from other fields that have not been tried in rounds 1 to 4 (check the list first): databases (vectorised against compiled engines, morsels), game physics (sub-stepping, islands, sleeping bodies, constraint graph colouring), robotics solvers (articulated-body recursion as an exact O(n) solve on trees), compilers (superoptimisation, e-graphs over the model's expressions), ML systems (operator fusion, learned warm starts with a verified fallback), signal processing, high-frequency trading (latency engineering), weather models. At least ten, each with its cheapest falsification; expect one or two survivors.
5. Fixed costs: what a run does once that ngspice does not (planning, symbolic, schedules, output setup), and what can be deferred, cached or dropped.
