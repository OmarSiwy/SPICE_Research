# 6. Building with blocks

## Subcircuits

A subcircuit is a circuit with a name and a list of nodes to connect to. You write it once and call it with `X`.

```spice
A buffer from two inverters
.model nch nmos level=1 vto=0.4 kp=200u
.model pch pmos level=1 vto=-0.4 kp=100u

.subckt inv in out vdd wn=1u
mn out in 0   0   nch w={wn}   l=0.18u
mp out in vdd vdd pch w={2*wn} l=0.18u
.ends

.subckt buffer in out vdd
x1 in  mid vdd inv
x2 mid out vdd inv wn=4u
.ends

vsup vdd 0 1.8
vin  in  0 1.8
xb   in out vdd buffer
.op
.save v(out) v(xb.mid)
.end
```

```text
Operating Point: 1 point
  v(out)                   1.800000e0
  v(xb.mid)                1.163571e-9
```

- The nodes on the `.subckt` line are its connections, matched by position with those of the call.
- All other nodes inside are its own. From outside, `mid` in `xb` is `xb.mid`, and an element inside is `xb.x1.mn`, or with its letter before the path, as ngspice and ESpice write it: `i(v.xb.v1)` is the current of `v1` in `xb`. A `.save`, a `.meas` and a formula may name both. An element outside may stand at a node inside, `r7 xb.mid 0 1k`; a node that the `.subckt` lists is its caller's, and has the caller's name.
- `wn=1u` on the `.subckt` line is a parameter with a default. A call may give another value. A `.param` inside the body is a parameter too, and a call may give it as well.
- A value on a call may name the call's others: `xm d g s b nfet w=2u nf=4 ad='w/nf*0.2u'`, the way layout tools write it. It means the block's plain numbers first, given or default, then what the call computes before it in the block's order, and only then what the caller calls so.
- A name that a body does not define is its caller's, or the caller's caller's, and at last the deck's: a `{w}` in a block without a `w` of its own is that of whoever calls it.
- `m=4` on a call makes four of it side by side; on a call inside a call the two multiply.
- A subcircuit may call others and define its own. It may not call itself.
- `.model` cards inside a subcircuit belong to it alone.
- `.ic` and `.nodeset` inside a subcircuit are of each of its calls, with the values of that call: `.ic v(q)={vdd}`. A card outside for the same node, `.ic v(xb.q)=0`, goes before it; ngspice takes whichever comes later in the deck, so where the two differ the program says so. A `.save` inside has every node and current kept, with a warning. Every other card that asks for something stands outside.

`.global vdd` makes one node the same everywhere, so that it need not be on every list. Use it for supplies, if at all: a list you can read is worth more than a line saved.

## Files

```text
.include "cells/logic.inc"
.lib "corners.lib" fast
```

`.include` reads a file in place. `.lib file name` reads one named part of a file, which looks like this:

```text
.lib fast
.param speed=1.2
.include "fast_models.inc"
.endl
.lib slow
...
.endl
```

A path is found from the folder of the file that names it, not from where you stand. A file is read once, however often it is named.

## Conditions

```text
.if (corner == 1)
.include "fast.inc"
.elseif (corner == 2)
.include "slow.inc"
.else
.include "typical.inc"
.endif
```

The condition is any expression of parameters defined above it. The branches not taken are not read at all, so what they name need not exist. Inside a subcircuit a condition is each call's to answer, by the call's values and the subcircuit's defaults, as in ngspice: IHP's transistors choose by their fingers so. It may ask nothing the circuit decides, a voltage or a current, and one outside of all subcircuits may not use `temper`, as in ngspice.

Corners in one go: with `.step param corner list 1 2 3` each run takes its own branch, and so does each point of a `.dc` over a parameter and each run of an `.mc` that draws one. Analysis and option cards (`.tran`, `.option`, `.ic`, `.meas`, ...) are the whole deck's: in a branch that a step turns they are refused.

Next: [analyses](7-analyses.md).
