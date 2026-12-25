# Operating points that time would not hold (DECISIONS C15)

`vs-ngspice/matrices.zig` writes `G` and `C` at a point that `vs-driver` answered; `study.py` asks of them whether the point is a latch between its
states. `python3 study.py self` checks it on circuits by hand. It needs numpy and scipy.

## The study, 25 December 2026

`study.py`'s test is `cells`: `G + 1e7 C`, each row matched to a column, is cut where an entry is under `eps` of its row's matched one; of each strongly connected part the determinant's sign
is compared with that of `G + 1e15 C`. An odd number of real roots between the two shifts turns it. The oracle is an eigensolver, dense up to some 1,500 unknowns, Arnoldi above.

| Point | n | Real growing roots over 1e7/s | Cells told |
|---|---|---|---|
| `caravel_clocking_use`, C14's dropped form: fell after 18 ns in ngspice | 5,166 | 1, at 1.198e9 | 1 |
| `mem_plus` as `vs-driver` finds it | 17,788 | at 2.564e9, its direction on 12 nodes, the ones in the middle | 6, those 12 nodes and no other |
| `mem_plus` with every cell put in the middle, as `circuit-spice` finds it | 17,788 | not asked; 2,048 nodes in the middle | 1,024, those 2,048 nodes and no other |
| `latches_1k`: "no input tells them which way" | 502 | 250, at 2.53e9 | 250 |
| `mcnc_latch`, bipolars | 65 | 1, at 1.2e9 | 1 |
| `caravel_clocking_use`, `caravel_clocking`, `digital_pll`, `dac` as they stand | 4,163 to 6,366 | none | 0 |
| `smult20`, `pc_frame` as they stand | 28,759, 35,098 | none between 0 and 6e9 | 0 |
| 111 more circuits: the open coverage set and our own decks, without `chip2`, `layout_rw` (no point) and the grids and layouts past 100,000 | | none in the 15 asked | 0 |

- `eps` from 0.003 to 1e-5 gives this table; at 1e-6 the seven large points still do. **From 0.01 up it misses `mem_plus`:** a series resistance of 0.02 S stands beside the 1e-4 S that closes the loop.
- *Oscillators are told apart.* Two rings (137 and 124 growing pairs), a VCO and a Colpitts have growing roots that swing, and no cell is told: a pair turns no sign.
- The root's own direction on `caravel_clocking_use` has its ten largest entries on the cell told, `n1259` among them, which moved first in ngspice. exp(1.198e9 x 18 ns) is 2e9: a nanovolt reaches a volt in the time it stood.
- All of `mem_plus`, `latches_1k` and `mcnc_latch` came from plain Newton. A test kept for climbs that needed another rung would see none of them.

**The cheap form gives the same table** (`cells_cheap`): 125 of 125 points as wanted at `eps` 0.003, 0.001 and 0.0001. It takes `G` as the last Newton iteration left it, 1e6 S from every node to ground in
place of `C` at a femtosecond, since the parity of the real growing roots does not ask which positive capacitances stand there, and the pivots of `G`'s own factor as the matching. So a session of operating
points, which builds no `C`, has all of it when it ends.

*What fails.* The sign of the whole determinant: equal cells cancel. Counting the pivots that change sign in one order: 8 to 20 do on points that hold, in pairs within a cell, for 23 on the false one.
A random push in every unknown and four linear time steps at each of five lengths (`push`): it tells 20 to 400 nodes on every point that holds, for a push grows on its way down a chain of gates, and
more steps to outlast that cost more. Roots under 1e7/s are no latches here: a node without a DC path has a root at zero, which rounding puts at 1e3 to 2e6.

*The three largest points* have inverse iteration for their oracle: at a real shift it ends at the root nearest to it, and at 3e8 and 3e9 on `smult20` and `pc_frame` it ends at the slowest modes, so no real root
lies between 0 and twice the larger. Arnoldi had listed one at 1.8e8 on `pc_frame`, unconverged: iteration at that very shift leaves it for the slow modes, from two starts.

**The form in the core** (`cells_recut`) gives the table on 125 of 125 points too: the core's structural matching in place of pivots, so that it depends on no solver; an entry measured against its row's largest;
a cell of over 64 unknowns cut again at 0.01 and 0.1, for a coarser cut only ever misses. At 32 unknowns `mcnc_latch` is missed. What stays larger at the last cut is resistor mesh.

*Not seen by it:* a latch of ideal voltage sources by formula. It has no capacitance that would set a rate, and a conductance to ground changes nothing against such a source.

**What it costs** (one core, the least of 45 runs, of 10 for `ecl_chain_1k` and `mem_plus`; a quiet window; C14's driver against this one):

| Operating point | Iterations | us | More, us | |
|---|---|---|---|---|
| `latch` | 2 | 47 | 0.7 | 1.5% |
| `schmitt_sweep` | 10 | 30.5 | 1.3 | 4.3% |
| `opamp_two_stage` | 2 | 70 | 2.3 | 3.3% |
| `mcnc_latch` | 23 | 105 | 1.9 | 1.8% |
| `logic_100` | 2 | 209 | 7.8 | 3.7% |
| `latches_1k` | 2 | 1,634 | 37 | 2.2% |
| `logic_1k` | 2 | 1,462 | 38 | 2.6% |
| `logic_10k` | 2 | 15,058 | 358 | 2.4% |
| `ecl_chain_1k` | 1,274 | 307,603 | 1,511 | 0.5% |
| `mem_plus` | 65 | 347,648 | 1,865 | 0.5% |

Allowed was one iteration of the climb or a twentieth of it, whichever is more; the dearest, `schmitt_sweep`, takes 0.43 of that.

*Not known yet:* two latches inside one cell cancel, seen nowhere so far.

**In the core** (`src/solver/nonlinear/undecided.zig`, asked by `vs-driver` over 121 points of the table, 25 December 2026): 6 and 1,024 cells of `mem_plus`, 250 of `latches_1k`, 1 of `mcnc_latch`, none elsewhere.
Its price on one core, the least of five pairs of runs, ALONE: 0.2 us on `opamp_two_stage`, 1.4 on `schmitt_sweep` (4.6%, the dearest share), 326 on `logic_10k` (2.2%), 909 on `mem_plus` (0.3%).
