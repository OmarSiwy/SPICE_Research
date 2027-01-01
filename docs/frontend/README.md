# Writing netlists

A netlist is a text file that says what a circuit is made of and what you want to know about it. This guide teaches the whole language that `circuit-spice` reads, from the first divider to a test bench that measures a delay over a sweep. The language is ngspice's, as ESpice reads it, so most ngspice decks run unchanged.

Every deck on these pages is complete. Copy it into a file and run it. The test suite runs them all and checks the numbers printed here.

| Read | To learn |
|---|---|
| [1. Your first netlists](1-first-netlists.md) | a divider, an RC step, an RC corner: the shape every deck has |
| [2. The language](2-language.md) | lines, comments, numbers, names, parameters, expressions, functions |
| [3. Elements](3-elements.md) | R, C, L, V, I, E, G, F, H, D, Q, M, J, Z, N, X: one section each |
| [4. Sources](4-sources.md) | constants, pulses, sines, piecewise lines, small signals |
| [5. Models](5-models.md) | `.model`, transistor levels, bins, process kits, your own Verilog-A |
| [6. Building with blocks](6-blocks.md) | subcircuits, libraries, includes, conditions |
| [7. Analyses](7-analyses.md) | operating point, sweeps, small signal, transient, noise, and their options |
| [8. Test benches](8-test-benches.md) | measuring, saving, stepping; eight benches to copy |
| [9. When a deck is refused](9-refusals.md) | reading the messages; what is not built; where this differs from ngspice |
| [Reference](reference.md) | every card and element on one page |

## Running one

```sh
python3 -m ziglang build programs --prefix out     # once
out/bin/circuit-spice amplifier.sp
out/bin/circuit-spice amplifier.sp out=amplifier.csv
out/bin/circuit-spice check amplifier.sp           # read and build, run nothing
```

`circuit-spice` prints operating points and measurements. With `out=` it writes every plot to a file: `format=csv` (the default, one file a plot: `amplifier.csv`, `amplifier.csv.2`, ...) or `format=raw`, ngspice's binary raw file, which ngspice, KiCad and gwave open. It ends with 0 when everything ran, 1 when an analysis did not complete, 2 when the deck was refused.

The build has a few models by default: BSIM4, PSP 103, MOS level 1, the diode and the linear controlled sources. Bipolar transistors, JFETs and the other MOS levels are built with `-Dmodels=all`, or by name: `-Dmodels=bsim4va,diode,gummel_poon`. The first build with a new model takes a while; later ones do not.

From a program of your own, `src/text/control/root.zig` is the same reader as a library: `frontend.read`, then `deck.simulate`, or `deck.build` for the circuit alone.
