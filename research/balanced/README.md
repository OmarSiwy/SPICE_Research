# Operating points that time would not hold (DECISIONS C15)

`vs-ngspice/matrices.zig` writes `G` and `C` at a point that `vs-driver` answered; `study.py` asks of them whether the point is a latch between its
states. `python3 study.py self` checks it on circuits by hand. It needs numpy and scipy.

## The study, 25 December 2026

| Point | n | Real growing root above 1e7/s (oracle) | Cells turned |
|---|---|---|---|
| `caravel_clocking_use`, C14's dropped form: fell after 18 ns in ngspice | 5,166 | one, 1.198e9 | 1 |
| `caravel_clocking_use` as it stands | 5,166 | none | 0 |
| `caravel_clocking` | 5,166 | none | 0 |
| `digital_pll`, both forms | 4,163 | none | 0, 0 |
| `dac` | 6,366 | none | 0 |

*Cells turned* is the test: the matrix `G + 1e7 C`, each row matched to a column, is cut where an entry is under `eps` of its row's matched one; of each strongly
connected part the determinant's sign is compared with that of `G + 1e15 C`. An odd number of real roots between the two shifts turns it. The table is the same for `eps` 0.3, 0.1,
0.03, 0.01 and 0.001. The root's own direction has its ten largest entries on the nodes of the cell told, `n1259` among them, which moved first in ngspice. exp(1.198e9 x 18 ns) is 2e9: a disturbance of
a nanovolt reaches a volt in the time it stood.

*What does not work.* The sign of the whole determinant: equal cells cancel. Counting the pivots that change sign between the two shifts in one pivot order: 8 to 20 do on
points that hold, in pairs within a cell, and 23 on the false one. Roots under 1e7/s are no latches here: a node without a DC path has a root at zero, which rounding puts at 1e3 to 2e6.

*Not known yet:* `mem_plus`, the second false point; `smult20` and `pc_frame`; oscillators; what it costs in the core.
