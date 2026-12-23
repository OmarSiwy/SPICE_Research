# Kill lines of the operating-point group, written before any rule was switched on

Harness: `op.cpp`, PSP103 without a limiter and a plain diode, ngspice's Newton and ladder. Set P (PSP103): chain-3, 5, 10,
20, 50, middle-5, 20, ring-3, 5, 9, latch-2, 8, regulated-2, 10, 20, feedback-4, 10. Set D (diodes): string-3, 6, 12,
bridge-1, 3, 6, clamps-4, 16, logdac-8, 16. Totals are sums of iterations; "converges" is judged against rule=none.

| Idea | Killed if |
|---|---|
| ES-DVOPT, ES-DV (the same rule on a card) | at its best bound of 0.5, 1 and 2 V the clamp saves under 20% of set P's iterations, or a circuit stops converging |
| ES-DVscale | at its best bound the scaled update saves under 20% against the clamp at its best, or a circuit stops converging |
| r1-A7 | under 20% fewer iterations than pnjlim over set D |
| D-L7 | judging internal nodes as nodes (floor=node) against as currents (floor=flow) changes neither convergence nor 5% of set P's iterations |
| dec-C2 | no more than one circuit of either set loses convergence or 20% of its iterations when a rung may stop at its own limit (least=50 and least=0) |

Added at 14:36 (the commit's time), before any of these options was run (that no circuit of sets P, B and D fails both ladders was already known):

| Idea | Option of `op.cpp` | Killed if |
|---|---|---|
| dec-C3, the device gmin rung | `ladder=device` | over the circuits that need a ladder it takes no fewer iterations than the diagonal rung and saves no circuit |
| D-C3o, dec-C3, the operating point by transient | `ladder=transient` (a capacitor at every node, implicit steps that grow while they converge) | no circuit needs it, and it takes more iterations than the ladder on those that need one |
| ES-elim | `elim=1`: each device's internal nodes solved with its terminals held, before every iteration | under 20% fewer iterations on set P or set B |
| r3-X11 | `mismatch=0.05`: 20 samples with every width off by up to 5%, from the nominal solution, against the start moved by one solve on the nominal factor | under 1.3x fewer iterations, that solve counted as one |
| cA01-arc | `sweep=60`: a Schmitt trigger's input up and down, each point from the last | the plain sweep passes both folds, within one point of where a sweep of ten times the points has them, in at most 100 iterations a point |

Two repairs, before their first run: the pseudo-transient may start a sweep's point from the last one (`from=last`), killed for
folds if a point past a fold still costs over half of the ladder's iterations or lands on another branch; ES-elim beside the clamp
counts the inner evaluations a device too (`inner`), killed if outer iterations plus inner evaluations are not fewer than without it.

cA01-arc was not killed by its line above (343 iterations at the worst point), so the step itself is built, `arc=1`: where a
sweep's plain Newton fails, pseudo-arc-length from the last two points until the source comes past the point asked for. Before its
first run: killed if past the folds it takes no fewer iterations than the device gmin rung started from zero (240 at 60 points), or
ends on another branch than that rung.

D-ST4, before its first run (`torn=<volts>`: the start puts a rail that no ideal source reaches at a guess, and the gates behind it
at that guess or zero; `giveup=10`: from zero after ten iterations, as the core; `giveup=3`: after a third move that is over half of
the second; `giveup=0`: never). Circuits: `regulated-2`, 10, 20 and `follower-2`, 10, 36 (a source follower feeds the rail), guesses
0, 0.6, 1.2 and 1.8 V, with the clamp and without. Killed if `giveup=3` takes more iterations in total than the start from zero.

D-ST4's repair, before its run: the rail starts at what its own regulator or follower gives with no load (`follower-0`,
`regulated-0`, solved first; its iterations are added). Killed if the sum is not under the start from zero on the followers.

SH-limit, before its model was built: PSP103 with its thermal node (`psp103t.va`), one transistor and chains of them, thermal
resistances that heat them by 1 to 300 K, from zero and with the clamp of 1 V on the voltages (which leaves the thermal node alone).
`thermal=100` compresses a step of a thermal node over 100 K to 100 + log10(step / 100), as ngspice does. Killed if it saves under
20% of the iterations over the set and no circuit converges only with it.
