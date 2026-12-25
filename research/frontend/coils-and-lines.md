# Coupled coils and lines: the reader's half

25 December 2026, written before any code; `K`, `U` and `T` are built since (DECISIONS NL24, NL26, NL28). The core's half is `research/lines/README.md`. What is measured here was measured with ngspice 47;
sizes in lines are estimates.

**The short of it:** `K` and `U` need nothing of the core. `K` is written with parts it has, and gives ngspice's answer on ngspice's
own time points. `T`, `O`, `Y` and `P` wait for the core's table of lines; what the reader will hand it is below.

## What decks write

| | Decks of our corpus (1,097) refused for it | ngspice's own examples and tests | Both kits |
|---|---|---|---|
| `K`, coupled coils | 5 | 14 files | none |
| `T`, a line without loss | 7; 9 write one, all `z0= td=` | none with a `T` card | none |
| `O`, a line with loss | 14 | 18 | none |
| `Y`, an older line with loss | 10 | 14 | none |
| `P`, coupled lines | 10 | 17 | none |
| `U`, an RC line | 2 | 1 | none |

A kit has no such card, so nobody meets one by using a transistor: they come with a package, a board, an inductor's or a
transformer's equivalent circuit.

## K: the reader alone

### What the card means, measured

| Card | ngspice 47 |
|---|---|
| `K1 L1 L2 0.5`, `k=0.5`, `coefficient=0.5` | `M = k sqrt(L1 L2)`; the dots at the first nodes; the order of the two says nothing, the sign of `k` does |
| `K1 L1 L2 L3 0.5` | every pair of the three |
| two cards for one pair | they add |
| a coil with `tc1`, `dtemp` | `M` of the coils as they are at that temperature |
| a coil with `m=4` | `M` of one of them, the voltage of all four side by side |
| no number | 0 without a word; here refused |
| `k = 1` | runs |
| a group no real coils can be (`k = 1.2`; 0.5, -0.3, 0.8 of three) | warns "not positive definite" and runs, to 1e62 V in the bench below |
| a coil inside a call, from outside | `l.x1.l1`; `x1.l1` is refused |
| `k={kk}` in a subcircuit | as any value |

### How it is written with what the core has

A coil's whole flux is `L1 i1 + M i2`. Put the coil `L1` behind a wire whose current is `i1`, and beside it a source that takes
`(M / L1) i2` out: the coil then carries `j1 = i1 + (M / L1) i2`, and `L1 dj1/dt` is the voltage it should be.

```spice
* K1 L1 L2 k, with L1 a 0 and L2 b 0
vw1 a  z1 0
l1  z1 0  {L1}
h1  y1 0  vw1 1
g12 z1 0  y2 0 {-M/L1}
vw2 b  z2 0
l2  z2 0  {L2}
h2  y2 0  vw2 1
g21 z2 0  y1 0 {-M/L2}
```

Three things follow. The flux the step control tests is `L1 j1`, the coil's whole flux, which is ngspice's rule
(`ind/indtrunc.c:24` over `indload.c:64`), so the table the core's page asks for is not needed. `i(l1)` is the wire's current. And
nothing is inverted, so `k = 1` is exact and a coupling not given costs nothing.

### Measured against ngspice's K

Written out by a script before there was a card; the card gives the same, and 200 coils in 0.26 s, for all its couplings are one batch. A source of 10 MHz through 50 ohms, the second coil on
100 ohms and 100 pF, 1 us, steps of 1 ns at most, `reltol=1e-6`; the largest difference anywhere:

| | Points, ours and ngspice's | Apart |
|---|---|---|
| `k` = 0.5 and -0.5 | 1,419 and 1,419 | 1.4e-12 V of 0.37 |
| `k` = 0.999 | 1,379 and 1,379 | 2.6e-11 V of 0.72 |
| `k` = 1 | 1,353 and 1,353 | 3.6e-11 V of 0.72; 7.9e-13 A of 15 mA |
| three coils, 0.5, 0.3, 0.8 | 1,581 and 1,581 | 7.5e-13 V |

By itself, without ngspice: two equal coils with a capacitor each, let go from 1 V and 0 V, are two modes with `1/sqrt((L ± M) C)`.
With the form tried first (below) both programs are the same distance from that: 1.76e-3 V at steps of 1 ns, 3.0e-4 at 0.25 ns.

Groups, a clock not taken alone, whole program, 509 points:

| Coils, couplings | Ours | ngspice |
|---|---|---|
| 2, 1 | 0.01 s | 0.01 s |
| 30, 369 | 0.07 s | 0.04 s |
| 100, 1,629 | 0.22 s | 0.14 s |
| 200, 3,429 | 0.45 s | 0.33 s |

*Tried first and dropped:* the inverse of the group's inductances, whose coils are uncoupled. As exact, but `k = 1` has no inverse
(at `1 - 1e-8` it is 1.6e-7 V off), an impossible group asks for a negative coil, and the inverse fills up: 100 coils took 1.35 s.
With a wire for every coupling instead of one a coil, 29 s.

### What it costs, and what it does not settle

- Three unknowns more a coupled coil (two nodes, a current), two sources a coupling. A coil that no `K` names stays as it is.
- The held factor: whether it takes a node's row that reads such a current is `solver`'s to say. If not, such a circuit takes the
  other way through, as today with any `F` or `H`.
- A package with thousands of couplings is where a batch of the core would pay. Nobody has one here.
- An impossible group: I propose to refuse it by name with the coils' names, not to warn. Its answer is energy out of nothing.
- About 90 lines in the reader. **Oracle:** the modes above, ngspice's `K`, `v2 = w M i1` by hand.

## U: the reader alone

ngspice turns `U1 a b ref model l=100u n=10` into a ladder of `n` pairs of ordinary resistors and capacitors, in lengths that grow by `k`
from both ends (`urc/urcsetup.c`), or of diodes where the card has `isperl`. The reader can do the same. About 60 lines for 3 decks:
small, and last.

## T: what the reader will hand to the core

A row a line:

| Field | What it is |
|---|---|
| `ends: [2][2]NodeId` | plus and minus of end 1, then of end 2; each pair has a reference of its own |
| `ohms` | `z0`, above zero; for `m` calls side by side the reader has divided it by `m` |
| `seconds` | the delay, above zero |
| `start: [2]{ volts, amperes }` | what an end stands at when a run starts under `uic`; zeros else, and read by nobody then |
| `corner: { rel, abs }` | how far a slope has to turn to be sent on as a corner, 1 and 1 unless the card says so |

Back I need the current into each end as an unknown with a name of its own (ngspice's `t1#i1` and `t1#i2`), and which line it is when one is refused.

The card:

| Card | ngspice 47 |
|---|---|
| `z0=50 td=1n`; `zo=50` | as written |
| `z0=50 f=1g nl=0.5` | `td = nl / f` |
| `z0=50` alone | `f` is 1 GHz and `nl` a quarter: 0.25 ns, without a word. Here refused: a line without a length |
| `td` and `f`, `nl` | `td` counts |
| no `z0` | refused |
| `m=`, `len=`, a value without a name | refused |
| `rel=`, `abs=` | taken, though its table lists them as answers alone: when a change of slope is a corner that travels; `rel=0.01` takes 143 points for 131 |
| `ic=v1,i1,v2,i2`; `v1=` and the like | under `uic` |
| `td=0` | runs to nonsense; here refused |

`.ac`, `.noise` and `.sp` need the core's `exp(-j w td)`; `.pz`, `.hb`, `.pss` and what rests on them are refused by name.

## O, Y, P: what the reader will hand to the core

- **O**, `.model ltra r= l= g= c= len=`, per length. ngspice takes RLC, LC, RC and RG and refuses the rest: RL, any `g` beside `l` or `c`, no
  `len`. A line with `r = 0` is T's. RG has no time in it: two resistors' worth, and the reader could write it so.
  Of the card's sixteen words eleven steer ngspice's own way of folding (`rel`, `compactrel`, `steplimit`, `nocontrol`, `quadinterp`, ...): the
  core's sums of exponentials have no use for them. They are named once in a note and left out.
- **Y** (`txl`: `r l g c length`) says what O says. One table would do for both; that its answers are ngspice's `txl` answers is not wanted,
  for ngspice's two lines differ from each other.
- **P** (`cpl`: triangles of `r l g c`, `length`) is several lines that touch. After O.

## The order I propose

1. `K`, now: the reader alone, one branch.
2. `T`, when the core has its table: the reader's card is some 40 lines.
3. `O` and `Y` on it. Then `P`, then `U`.
